# S5LBox upstream

- Source: https://github.com/j0shua-SYSON/S5LBox
- Commit: `e2da92f6c8a97bf5a2dec72fc3378e46fc721fc5` (2026-11-16)
- License: MIT. See `LICENSE` and `S5LBox-LICENSE.txt`.
- Vendored: `app/Sources` (without `main.m`, `AppDelegate.h/m` and
  `VMSceneDelegate.m`), `core/src` (without `jit/`), the selected `tools/*.c`
  and headers, and the `GuestPackages` resources.
- Local change: `app/Sources/SecIdentityPriv.h` declares the private
  `SecIdentityCreate`, and `VMUSBPairing.m` imports it. Newer clang rejects the
  implicit declaration.
- Local change: user-visible names say ePhone or iPhone OS, not S5LBox. The
  engine screens use ePhone back with a Close button. Internal class names,
  error domains, bundle identifiers and the MIT notice are unchanged.

`S5LBox/Generated/a64_static_handlers.S` is not committed. Generate it before
XcodeGen:

```sh
mkdir -p S5LBox/Generated
python3 S5LBox/tools/gen_a64_static.py S5LBox/Generated/a64_static_handlers.S
```
