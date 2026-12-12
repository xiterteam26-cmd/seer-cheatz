# SEER CHEATz (iOS dylib)

Floating in-game menu + runtime memory patcher, built as a plain `.dylib` that
gets injected into the Free Fire IPA. No Substrate hooks are used, so it works
both on jailbroken devices and on a re-signed / sideloaded IPA.

```
FMMenu/
├── Makefile
├── control
├── FMMenuMain.mm        entry point (__attribute__((constructor)))
├── FMPatchEngine.mm     module base, pointer chains, signature scan, writes
├── FMMenuUI.mm          floating button + switch panel (pass-through touches)
├── offsets.json         patch definitions (the real config)
├── tools/offsetfinder.js  Frida helper: value scan, chain search, AOB dump
├── build.sh
└── .github/workflows/build.yml
```

## 0. Menu name

The name shown in-game is `SEER CHEATz`; the floating button reads `SC`.
Both live at the top of `FMMenuUI.mm`:

```objc
static NSString *const kFMMenuName = @"SEER CHEATz";
static NSString *const kFMMenuFab  = @"SC";
```

Change those two strings and rebuild — nothing else hard-codes the title.
The `.deb` display name is in `control` (`Name: SEER CHEATz`).

## 1. Build the dylib

**Option A — GitHub Actions (no Mac needed)**
Push this folder to a repo and run the `build-dylib` workflow. It installs
Theos + the iOS SDK on a macOS runner and uploads `FMMenu.dylib` as an artifact.

**Option B — local Theos**
```bash
export THEOS=$HOME/theos
./build.sh
# -> .theos/obj/.../FMMenu.dylib
```

## 2. Inject into the IPA

| Situation | How |
|---|---|
| Jailbroken | `dpkg-deb -b .theos/_ ./FMMenu.deb` then install, **or** copy the dylib to `/usr/lib/TweakInject/` |
| TrollStore | TrollFools → pick the IPA → add `FMMenu.dylib` |
| Sideload / ESign / Sideloadly / Azule | re-sign the IPA with dylib injection, put `FMMenu.dylib` in `Payload/<App>.app/Frameworks/` (load path is `@executable_path/Frameworks/FMMenu.dylib`) |
| macOS/PC tooling | `insert_dylib @executable_path/Frameworks/FMMenu.dylib <binary>` before re-signing |

The bundle id changes each time Garena ships an update, so re-sign after every
game update and re-check your offsets (they move too).

## 3. Config format (`offsets.json`)

Placed at `Documents/FMMenu/offsets.json` inside the app container (or bundled
as `offsets.json`). Tap ⟳ in the menu header to reload without restarting.

```json
{
  "module": "",
  "patches": [
    {
      "id": "no_recoil",
      "title": "No Recoil",
      "subtitle": "float 0.0",
      "type": "float",
      "chain": ["0x1A2B3C0", "0x18", "0x2C"],
      "on": 0.0,
      "off": "original",
      "freeze": true,
      "show": true
    }
  ]
}
```

* `module` — empty = main executable, otherwise a substring of the image path
  (e.g. `"UnityFramework"`).
* `chain` — pointer walk: `chain[0]` is added to the module base, every next
  element is added **after** dereferencing the previous result.
* `signature` + `sig_offset` — alternative to `chain[0]`: AOB scan of `__TEXT`
  (`??` = wildcard), then `+ sig_offset`, then the rest of the chain.
* `type` — `float` / `int32` / `int64` / `int16` / `bytes`.
* `on` — value written when the switch turns on. `bytes` takes a hex string
  like `"C0 03 5F D6"`.
* `off` — `"original"` restores the bytes saved the first time the switch was
  flipped (so you can toggle features mid-match).
* `freeze` — re-writes the value every 50 ms. Needed for floats the engine
  keeps resetting; leave `false` for code patches.

## 4. Finding offsets

The example offsets shipped in `offsets.json` are **placeholders** — they are
not real game offsets and will do nothing.

### Fast route: `tools/offsetfinder.js` (Frida)

```bash
frida -U -f com.dts.freefireth -l tools/offsetfinder.js
```
```
mods()                    # loaded modules + base addresses
scan(1.5)                 # first float scan (main module)
# ...change the value in game (fire a shot, move)...
next(0.25)                # narrow to the new value
nextlt(0.25) / inc()      # or narrow by "smaller" / "increased"
list()                    # surviving hits as module+0xOFFSET
watch(0)                  # live-print hit #0
poke(0, 0.0)              # quick test write
refs(0)                   # find pointers that point at the hit -> build a chain
sig(0, 48)                # AOB signature around the hit (auto-masked)
json(0)                   # ready-to-paste offsets.json snippet
```

Typical loop for a value patch (recoil / spread / speed):
1. `scan(<current value>)` → narrow 2-3 times with `next()` / `inc()` / `dec()`
   until only a handful of hits remain.
2. `watch(i)` and change the in-game situation — the hit that moves with the
   stat is the right one.
3. `refs(i)` to find the owner object, then map the delta into `chain`
   (`[ownerOffset, delta1, delta2, ...]`).
4. `poke(i, target)` to confirm, then paste `json(i)` into `offsets.json`.

### Code patches

1. Decrypt the IPA (`frida-ios-dump`, `bagbak`, or a decrypted copy) and open
   the main binary in Hopper / IDA / Ghidra.
2. Locate the function (string references are fastest: `recoil`, `spread`,
   `damage`, `esp`).
3. Use the AOB signature of the instruction block — that survives most updates,
   hard addresses do not. `sig()` output above can be pasted directly into the
   `signature` field.
4. `"on": "C0 03 5F D6"` is `ret` — patching a function's first instruction to
   that disables the whole function.


## 5. Behaviour notes

* The overlay window sits at `UIWindowLevelAlert + 10` and uses a pass-through
  `hitTest:`, so touches that miss the widget reach the game normally.
* Switch state is persisted in `NSUserDefaults` and re-applied on next launch.
* `freeze` re-resolves the pointer chain every tick, so it survives object
  re-allocation (lobby → match transitions).
* If the menu does not appear, the game likely launched before the dylib was
  loaded — check the load command exists: `otool -L Payload/<App>.app/<App>`.
