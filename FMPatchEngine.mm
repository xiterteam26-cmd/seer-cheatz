//
//  FMPatchEngine.mm
//  FMMenu
//

#import "FMPatchEngine.h"

#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <string.h>

#pragma mark - raw memory helpers

static BOOL fm_write_mem(void *addr, const void *src, size_t len) {
    if (!addr || !src || len == 0) return NO;

    uintptr_t start = (uintptr_t)addr & ~((uintptr_t)vm_page_size - 1);
    size_t span = ((uintptr_t)addr + len) - start;

    kern_return_t kr = vm_protect(mach_task_self(),
                                  (vm_address_t)start,
                                  span,
                                  false,
                                  VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) return NO;

    memcpy(addr, src, len);
    return YES;
}

static BOOL fm_read_mem(const void *addr, void *dst, size_t len) {
    if (!addr || !dst || len == 0) return NO;
    memcpy(dst, addr, len);
    return YES;
}

static uintptr_t fm_module_base_with_name(NSString *needle) {
    uint32_t count = _dyld_image_count();
    if (needle.length == 0) {
        if (count == 0) return 0;
        return (uintptr_t)_dyld_get_image_header(0);
    }
    const char *c = needle.UTF8String;
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        if (strstr(name, c)) {
            return (uintptr_t)_dyld_get_image_header(i);
        }
    }
    return 0;
}

/// Returns the __TEXT segment range of the Mach-O image that starts at base.
static BOOL fm_text_range(uintptr_t base, uintptr_t *outStart, size_t *outSize) {
    if (!base) return NO;

    const struct mach_header_64 *hdr = (const struct mach_header_64 *)base;
    if (hdr->magic != MH_MAGIC_64) return NO;

    uintptr_t cur = base + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < hdr->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)cur;
        if (lc->cmdsize == 0) break;

        if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
            if (strcmp(seg->segname, "__TEXT") == 0) {
                uintptr_t slide = base - (uintptr_t)seg->vmaddr;
                *outStart = (uintptr_t)seg->vmaddr + slide;
                *outSize = (size_t)seg->vmsize;
                return YES;
            }
        }
        cur += lc->cmdsize;
    }
    return NO;
}

#pragma mark - signature scanning

static BOOL fm_parse_signature(NSString *sig, uint8_t *bytes, uint8_t *mask, size_t *len) {
    NSArray<NSString *> *tokens = [sig componentsSeparatedByCharactersInSet:
                                  [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    size_t n = 0;
    for (NSString *tok in tokens) {
        if (tok.length == 0) continue;
        if (n >= 256) return NO;
        if ([tok isEqualToString:@"?"] || [tok isEqualToString:@"??"] ||
            [tok isEqualToString:@"**"]) {
            bytes[n] = 0x00;
            mask[n] = 0x00;
        } else {
            unsigned int v = 0;
            if (![[NSScanner scannerWithString:tok] scanHexInt:&v]) return NO;
            bytes[n] = (uint8_t)(v & 0xFF);
            mask[n] = 0xFF;
        }
        n++;
    }
    *len = n;
    return n > 0;
}

static uintptr_t fm_scan(uintptr_t start, size_t size,
                         const uint8_t *bytes, const uint8_t *mask, size_t plen) {
    if (!start || size < plen || plen == 0) return 0;

    // Anchor on the first concrete byte so memchr can skip fast.
    size_t anchor = 0;
    while (anchor < plen && mask[anchor] == 0x00) anchor++;
    if (anchor >= plen) return 0;

    const uint8_t *p = (const uint8_t *)start;
    const uint8_t *end = p + (size - plen);
    const uint8_t anchorByte = bytes[anchor];

    while (p <= end) {
        const uint8_t *hit = (const uint8_t *)memchr(p + anchor, anchorByte,
                                                     (size_t)(end - p - anchor + 1));
        if (!hit) return 0;

        const uint8_t *cand = hit - anchor;
        BOOL ok = YES;
        for (size_t i = 0; i < plen; i++) {
            if (mask[i] && cand[i] != bytes[i]) { ok = NO; break; }
        }
        if (ok) return (uintptr_t)cand;

        p = cand + 1;
    }
    return 0;
}

#pragma mark - FMPatch

@interface FMPatch ()
@property (nonatomic, assign, readwrite) BOOL enabled;
@property (nonatomic, strong, nullable) NSData *originalBytes;
@end

@implementation FMPatch

- (instancetype)init {
    if ((self = [super init])) {
        _visible = YES;
        _freeze = NO;
        _signatureOffset = 0;
    }
    return self;
}

@end

#pragma mark - engine

@interface FMPatchEngine ()
@property (nonatomic, copy, readwrite) NSArray<FMPatch *> *patches;
@property (nonatomic, copy, readwrite, nullable) NSString *moduleName;
@property (nonatomic, copy, readwrite, nullable) NSString *loadError;
@property (nonatomic, copy, readwrite) NSString *configPath;
@property (nonatomic, strong) dispatch_source_t ticker;
@end

@implementation FMPatchEngine

+ (instancetype)shared {
    static FMPatchEngine *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[FMPatchEngine alloc] init]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _patches = @[];
        _configPath = @"";
        [self reloadConfig];
        [self startTicker];
    }
    return self;
}

#pragma mark config

- (NSString *)documentsConfigPath {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    if (paths.count == 0) return nil;
    NSString *dir = [paths.firstObject stringByAppendingPathComponent:@"FMMenu"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:NULL];
    return [dir stringByAppendingPathComponent:@"offsets.json"];
}

static const char *kEmbeddedConfigJSON =
"{\n"
"  \"module\": \"\",\n"
"  \"patches\": [\n"
"    {\n"
"      \"id\": \"no_recoil\",\n"
"      \"title\": \"No Recoil\",\n"
"      \"subtitle\": \"float 0.0 (placeholder offset)\",\n"
"      \"type\": \"float\",\n"
"      \"chain\": [\"0x0\", \"0x18\", \"0x2C\"],\n"
"      \"on\": 0.0,\n"
"      \"off\": \"original\",\n"
"      \"freeze\": true,\n"
"      \"show\": true\n"
"    },\n"
"    {\n"
"      \"id\": \"speed\",\n"
"      \"title\": \"Speed x2\",\n"
"      \"subtitle\": \"float 2.0 (placeholder offset)\",\n"
"      \"type\": \"float\",\n"
"      \"chain\": [\"0x0\", \"0x18\", \"0x30\"],\n"
"      \"on\": 2.0,\n"
"      \"off\": \"original\",\n"
"      \"freeze\": true,\n"
"      \"show\": true\n"
"    },\n"
"    {\n"
"      \"id\": \"nop\",\n"
"      \"title\": \"Patch instruction\",\n"
"      \"subtitle\": \"C0 03 5F D6 (ret)\",\n"
"      \"type\": \"bytes\",\n"
"      \"chain\": [\"0x0\"],\n"
"      \"on\": \"C0 03 5F D6\",\n"
"      \"off\": \"original\",\n"
"      \"freeze\": false,\n"
"      \"show\": true\n"
"    }\n"
"  ]\n"
"}";

- (NSString *)embeddedConfigJSON {
    // Fallback config. The offsets below are placeholders: fill them with the
    // values for YOUR game build (see README) or move a real offsets.json into
    // the app's Documents/FMMenu folder.
    return [NSString stringWithUTF8String:kEmbeddedConfigJSON];
}

- (NSData *)configData {
    NSString *path = [self documentsConfigPath];
    if (path) {
        NSData *data = [NSData dataWithContentsOfFile:path];
        if (data.length > 0) {
            self.configPath = path;
            return data;
        }
    }
    // Bundled copy (only present when the dylib is placed next to a resource folder)
    NSString *bundled = [[NSBundle mainBundle] pathForResource:@"offsets" ofType:@"json"];
    if (bundled) {
        NSData *data = [NSData dataWithContentsOfFile:bundled];
        if (data.length > 0) {
            self.configPath = bundled;
            return data;
        }
    }
    self.configPath = @"(embedded)";
    return [self.embeddedConfigJSON dataUsingEncoding:NSUTF8StringEncoding];
}

static NSNumber *fm_number(id v) {
    if ([v isKindOfClass:[NSNumber class]]) return v;
    if ([v isKindOfClass:[NSString class]]) {
        NSString *s = (NSString *)v;
        if ([s.lowercaseString hasPrefix:@"0x"]) {
            unsigned long long u = 0;
            [[NSScanner scannerWithString:s] scanHexLongLong:&u];
            return @(u);
        }
        return @(s.doubleValue);
    }
    return @(0);
}

static FMPatchType fm_type(NSString *s) {
    if ([s isEqualToString:@"int32"]) return FMPatchTypeInt32;
    if ([s isEqualToString:@"int64"]) return FMPatchTypeInt64;
    if ([s isEqualToString:@"int16"]) return FMPatchTypeInt16;
    if ([s isEqualToString:@"bytes"]) return FMPatchTypeBytes;
    return FMPatchTypeFloat;
}

- (void)reloadConfig {
    NSData *data = [self configData];

    NSError *err = nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (![root isKindOfClass:[NSDictionary class]]) {
        self.loadError = err.localizedDescription ?: @"invalid JSON";
        self.patches = @[];
        return;
    }

    NSDictionary *dict = (NSDictionary *)root;
    NSString *module = dict[@"module"];
    self.moduleName = [module isKindOfClass:[NSString class]] ? module : nil;

    NSMutableArray<FMPatch *> *list = [NSMutableArray array];
    NSArray *raw = dict[@"patches"];
    if ([raw isKindOfClass:[NSArray class]]) {
        for (NSDictionary *item in raw) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;

            FMPatch *p = [[FMPatch alloc] init];
            p.ident = item[@"id"] ?: [NSUUID UUID].UUIDString;
            p.title = item[@"title"] ?: p.ident;
            p.subtitle = [item[@"subtitle"] isKindOfClass:[NSString class]] ? item[@"subtitle"] : @"";
            p.type = fm_type([item[@"type"] isKindOfClass:[NSString class]] ? item[@"type"] : @"float");

            NSMutableArray<NSNumber *> *chain = [NSMutableArray array];
            id rawChain = item[@"chain"];
            if ([rawChain isKindOfClass:[NSArray class]]) {
                for (id off in rawChain) [chain addObject:fm_number(off)];
            }
            p.chain = chain;

            if ([item[@"signature"] isKindOfClass:[NSString class]]) {
                NSString *sig = item[@"signature"];
                p.signature = sig.length > 2 ? sig : nil;
            }
            if (item[@"sig_offset"]) p.signatureOffset = [fm_number(item[@"sig_offset"]) longLongValue];

            p.onValue = item[@"on"] ?: @(0);
            p.offValue = item[@"off"] ?: @"original";
            p.freeze = [fm_number(item[@"freeze"] ?: @(0)) boolValue];
            p.visible = item[@"show"] ? [fm_number(item[@"show"]) boolValue] : YES;

            [list addObject:p];
        }
    }
    self.patches = list;
    self.loadError = nil;
}

#pragma mark resolution

- (uintptr_t)moduleBase {
    uintptr_t base = fm_module_base_with_name(self.moduleName ?: @"");
    if (base) return base;

    // Main executable fallback.
    uint32_t count = _dyld_image_count();
    if (count == 0) return 0;
    return (uintptr_t)_dyld_get_image_header(0);
}

- (uintptr_t)resolveAddressForPatch:(FMPatch *)patch {
    uintptr_t p = 0;

    if (patch.signature.length > 0) {
        uint8_t bytes[256] = {0};
        uint8_t mask[256] = {0};
        size_t plen = 0;
        if (!fm_parse_signature(patch.signature, bytes, mask, &plen)) return 0;

        uintptr_t base = [self moduleBase];
        uintptr_t textStart = 0;
        size_t textSize = 0;
        if (!fm_text_range(base, &textStart, &textSize)) return 0;

        uintptr_t hit = fm_scan(textStart, textSize, bytes, mask, plen);
        if (!hit) return 0;
        p = hit + (uintptr_t)patch.signatureOffset;
    } else {
        if (patch.chain.count == 0) return 0;
        p = [self moduleBase] + (uintptr_t)patch.chain.firstObject.unsignedLongLongValue;
    }

    // Walk the pointer chain (index 0 already consumed).
    for (NSUInteger i = 1; i < patch.chain.count; i++) {
        uintptr_t value = 0;
        if (!fm_read_mem((const void *)p, &value, sizeof(value))) return 0;
        if (value == 0) return 0;
        p = value + (uintptr_t)patch.chain[i].unsignedLongLongValue;
    }
    return p;
}

#pragma mark encoding

static NSData *fm_bytes_from_hex(NSString *hex, NSUInteger *outLen) {
    NSMutableData *out = [NSMutableData data];
    NSArray<NSString *> *parts = [hex componentsSeparatedByCharactersInSet:
                                  [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    for (NSString *part in parts) {
        if (part.length == 0) continue;
        unsigned int v = 0;
        if (![[NSScanner scannerWithString:part] scanHexInt:&v]) continue;
        uint8_t b = (uint8_t)(v & 0xFF);
        [out appendBytes:&b length:1];
    }
    if (outLen) *outLen = out.length;
    return out;
}

- (NSData *)encodedValueForPatch:(FMPatch *)patch value:(id)value {
    if (!value) return nil;
    if ([value isKindOfClass:[NSString class]] &&
        [(NSString *)value isEqualToString:@"original"]) {
        return nil;
    }

    switch (patch.type) {
        case FMPatchTypeFloat: {
            float f = [fm_number(value) floatValue];
            return [NSData dataWithBytes:&f length:sizeof(float)];
        }
        case FMPatchTypeInt32: {
            int32_t v = (int32_t)[fm_number(value) longLongValue];
            return [NSData dataWithBytes:&v length:sizeof(v)];
        }
        case FMPatchTypeInt64: {
            int64_t v = (int64_t)[fm_number(value) longLongValue];
            return [NSData dataWithBytes:&v length:sizeof(v)];
        }
        case FMPatchTypeInt16: {
            int16_t v = (int16_t)[fm_number(value) longLongValue];
            return [NSData dataWithBytes:&v length:sizeof(v)];
        }
        case FMPatchTypeBytes: {
            if ([value isKindOfClass:[NSString class]]) {
                NSUInteger len = 0;
                NSData *d = fm_bytes_from_hex(value, &len);
                return d.length ? d : nil;
            }
            return nil;
        }
    }
    return nil;
}

- (BOOL)applyPatch:(FMPatch *)patch enabled:(BOOL)enabled {
    uintptr_t addr = [self resolveAddressForPatch:patch];
    if (!addr) return NO;

    NSData *target = enabled ? [self encodedValueForPatch:patch value:patch.onValue]
                             : [self encodedValueForPatch:patch value:patch.offValue];

    if (enabled) {
        // Remember the untouched bytes the first time we touch this address.
        if (!patch.originalBytes) {
            NSUInteger len = target.length ? target.length : 4;
            if (len > 64) len = 64;
            NSMutableData *buf = [NSMutableData dataWithLength:len];
            if (fm_read_mem((const void *)addr, buf.mutableBytes, len)) {
                patch.originalBytes = buf;
            }
        }
        if (target.length == 0) return NO;
        return fm_write_mem((void *)addr, target.bytes, target.length);
    }

    // Turning off: restore the saved bytes when we have them.
    if (patch.originalBytes) {
        return fm_write_mem((void *)addr, patch.originalBytes.bytes, patch.originalBytes.length);
    }
    if (target.length > 0) {
        return fm_write_mem((void *)addr, target.bytes, target.length);
    }
    return YES;
}

- (void)setPatch:(FMPatch *)patch enabled:(BOOL)enabled {
    patch.enabled = enabled;
    [self applyPatch:patch enabled:enabled];

    [[NSUserDefaults standardUserDefaults] setBool:enabled
                                           forKey:[@"fm.patch." stringByAppendingString:patch.ident]];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

#pragma mark freeze ticker

- (void)startTicker {
    if (self.ticker) return;

    dispatch_queue_t q = dispatch_queue_create("com.zaka.ffmenu.ticker", DISPATCH_QUEUE_SERIAL);
    self.ticker = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    dispatch_source_set_timer(self.ticker,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                              (uint64_t)(0.05 * NSEC_PER_SEC),
                              (uint64_t)(0.005 * NSEC_PER_SEC));

    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(self.ticker, ^{
        FMPatchEngine *strongSelf = weakSelf;
        if (!strongSelf) return;
        for (FMPatch *p in strongSelf.patches) {
            if (!p.enabled || !p.freeze) continue;
            NSData *target = [strongSelf encodedValueForPatch:p value:p.onValue];
            if (target.length == 0) continue;
            uintptr_t addr = [strongSelf resolveAddressForPatch:p];
            if (!addr) continue;
            fm_write_mem((void *)addr, target.bytes, target.length);
        }
    });
    dispatch_resume(self.ticker);
}

@end
