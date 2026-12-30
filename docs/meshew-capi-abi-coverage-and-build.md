# Meshew-capi ABI coverage and staticlib build mechanics

Research for [Research: meshew-capi ABI coverage and staticlib build mechanics](https://github.com/mestrode/femm-qt/issues/4). Research timestamp: 2026-12-30T00:34:00Z.

Bases examined:

- femm-qt `1b679081aafb62d54f6fd2c416eafbab4981590a` (`meshew` branch).
- meshew `9b6292131cdcad8397d842eb44f43708f468a820` (`main`, merge of PR #65).
- The consumption baseline is [Research: tangle consumption inventory and CI build prerequisites in femm-qt](https://github.com/mestrode/femm-qt/blob/c4eeac8fb5220ea773c843e401ccfe89b66590ba/docs/tangle-consumption-and-build-prerequisites.md).

## Conclusion

Yes for the current femm-qt source-level consumer surface, with one qualification: the Rust staticlib alone is not a drop-in replacement. The compatible unit is three parts:

1. the byte-identical C++ `tangle_mesh.h` header;
2. `crates/meshew-capi/src/tangle_mesh_fem.cpp`, compiled into femm-qt's `tangle_lib`;
3. the Rust staticlib (`libmeshew_capi.a` on Unix), which exports the four C entry points of the compatibility ABI; the shim uses the two FEMM entry points.

The five direct `tangle_mesh_fem` call sites and every `Mesh` field they currently read are covered. Host sources compile unchanged; only the build wiring changes. No femm-qt consumer needs a `float256`/`float128` header or C++ symbol. Three declared `Mesh` methods remain intentionally undefined because no host code calls them. Several unused fields remain empty or at defaults and are explicitly not guaranteed.

Sources: [femm-qt consumption inventory](https://github.com/mestrode/femm-qt/blob/c4eeac8fb5220ea773c843e401ccfe89b66590ba/docs/tangle-consumption-and-build-prerequisites.md), [meshew ADR 0002](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/docs/adr/0002-compat-layer-contract.md), [C++ shim](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/src/tangle_mesh_fem.cpp), [C++ header](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/include/tangle_mesh.h).

## Coverage matrix

| femm-qt requirement | meshew-capi coverage |
| --- | --- |
| `int tangle_mesh_fem(const std::string&, Mesh&)` | Implemented by the C++ shim over `tangle_femm_mesh`; this C++ symbol is not inside the Rust staticlib. |
| `vertices`: `x`, `y`, `marker` | Carried through `TangleFemmResult`; the shim also sets `id` to the array index. `attribs` and `lfs` keep empty/default values. |
| `triangles`: `v`, `region_attrib` | Carried through the C arrays and reconstructed by the shim. Other triangle fields keep defaults and are not guaranteed. |
| `segments`: `v0`, `v1`, `marker` | Carried through the C arrays and reconstructed by the shim. PBC bookkeeping fields on `Segment` keep defaults. |
| `edges` | Endpoint pairs are carried; `edge_boundary` stays empty and is not guaranteed. |
| `pbc_pairs`: `node_a`, `node_b`, `type` | Carried through `pbclist`. |
| `age_defs`, including both rings | All scalars used by fkn are carried, and the flattened ring array is reconstructed into `innerNodes` and `outerNodes`. |
| Status and error text | Success 0 and failure 2/3/4 match the host contract; bad calls use 1 and internal failures use 6. The shim clears `outMesh` on entry and re-emits the C message verbatim to `std::cerr`, preserving the `Error:` lines captured by libfemm. Success-path console notes are not reproduced. |
| Marker packing, ordering, region numbering | Produced by the Rust core and carried unchanged; the shim does not reimplement them. Behavioral parity remains a parity-gate question, not something the shim proves by itself. |
| `float256` / `float128` | No external femm-qt consumer includes `float256.h` or references these C++ symbols. The Rust core has its own internal `float256` implementation; it is not a C++ compatibility export. |
| `rebuildAdjacency`, `locateTriangle`, `hasEdge` | Declared in the compatible header but intentionally undefined in the shim. No current host caller exists; a future caller gets an honest link error. |
| `holes`, `regions`, `pbc_twin`, `pbc_node_type`, `pbc_defs`, `edge_boundary` | Left empty and documented as not guaranteed. No current host consumer reads them. |

Sources: [FEMM C header](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/include/tangle_femm_c.h), [shim implementation](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/src/tangle_mesh_fem.cpp), [shim round-trip test](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/tests/shim/roundtrip.cpp), [ADR 0002](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/docs/adr/0002-compat-layer-contract.md).

## Headers, includes, and symbol ownership

The crate ships three public headers under `crates/meshew-capi/include`:

| Header | Role and compatibility |
| --- | --- |
| `tangle_mesh.h` | C++ `Mesh` declarations and `tangle_mesh_fem`. It is byte-identical to both femm-qt's `tangle/tangle_mesh.h` and meshew's vendored copy. The compared SHA-256 was `4140476de90c59654d699a943cae100d517b4d5f007ddea80993d657344a208e` for all three files. A permanent mirror test compares the meshew copies. |
| `tangle_c.h` | In-memory C ABI. It is byte-identical to meshew's vendored `tangle_c.h`; femm-qt does not call this interface directly. |
| `tangle_femm_c.h` | File-based FEMM extension. It includes `tangle_c.h` and declares `TangleFemmResult`, `tangle_femm_mesh`, and `tangle_femm_free_result`. |

No `float256.h` is shipped in that include directory. Existing consumers keep `#include "tangle_mesh.h"`; the build exports `crates/meshew-capi/include` as `tangle_lib`'s PUBLIC include directory. The shim defines `TANGLE_STATUS_DEFINED` before including `tangle_femm_c.h` and then includes `tangle_mesh.h`, avoiding a duplicate `TangleStatus` enum definition.

The Rust staticlib exports these four unmangled C symbols, each implemented with `#[unsafe(no_mangle)]` and `extern "C"`:

- `tangle_triangulate`
- `tangle_free_result`
- `tangle_femm_mesh`
- `tangle_femm_free_result`

`nm` on the verified Linux archive showed all four as global `T` symbols. The C++ `tangle_mesh_fem(std::string const&, Mesh&)` symbol comes from separately compiling the shim and was also global `T` in the linked `femm_headless` and shim-round-trip binaries. The archive contains some mangled Rust-internal `Float256` symbols; those are not C++ `float256` ABI exports and are not a stable interface. No hidden-visibility setting or version script was found in the reviewed capi or femm-qt CMake configuration. The crate explicitly promises no ABI stability across meshew releases; the `struct_size` rule is append-only versioning, not a stable-ABI guarantee.

Sources: [header mirror tests](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/tests/mirror.rs), [C header](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/include/tangle_c.h), [FEMM C header](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/include/tangle_femm_c.h), [FFI exports](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/src/ffi.rs), [crate manifest](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/Cargo.toml), [ADR 0002 versioning contract](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/docs/adr/0002-compat-layer-contract.md).

## Staticlib build and link mechanics

The workspace pins Rust `1.101.0` in `rust-toolchain.toml`. The crate builds as `staticlib`, `cdylib`, and `rlib`; the `rlib` exists for integration tests. From the meshew checkout root:

```sh
cargo build -p meshew-capi --release
```

Artifact paths:

| Platform | Staticlib | Verification status |
| --- | --- | --- |
| Linux | `target/release/libmeshew_capi.a` | Built and linked locally; also exercised by `capi-compat` and `shim-compat` CI. |
| macOS | `target/release/libmeshew_capi.a` in the documented Unix CMake path | Not built or linked in this research; meshew has no macOS CI job. |
| Windows GNU / MinGW | `target/release/meshew_capi.lib` | Covered by the `windows-smoke` compile and round-trip job, not by a full Qt femm-qt build. MSVC is out of scope. |

For femm-qt, `tangle_lib` compiles `crates/meshew-capi/src/tangle_mesh_fem.cpp` instead of `tangle/tangle.cpp` and `tangle/float256.cpp`, publishes the capi include directory, and links the staticlib. The exact patch is [femm-qt-tangle-lib.patch](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/tests/shim/femm-qt-tangle-lib.patch), and the full CMake example is in [docs/compat-femm-qt.md](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/docs/compat-femm-qt.md).

Linux links the shim with `pthread`, `dl`, and `m` in the documented CMake path. A local `RUSTFLAGS="--print native-static-libs" cargo build -p meshew-capi --release` probe reported:

```text
native-static-libs: -lgcc_s -lutil -lrt -lpthread -lm -ldl -lc
```

The verified full femm-qt Linux build succeeded with the documented explicit `pthread;dl;m` set and no additional `MESHEW_NATIVE_LIBS`. MinGW uses the rustc-reported set through `RUSTFLAGS="--print native-static-libs"` and [capi-link-flags.sh](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/tests/shim/capi-link-flags.sh). macOS must query its own rustc native-library output on macOS; the Linux list must not be assumed to be the macOS link interface.

Sources: [workspace manifest](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/Cargo.toml), [toolchain pin](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/rust-toolchain.toml), [crate manifest](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/Cargo.toml), [compat build guide](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/docs/compat-femm-qt.md), [CI workflow](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/.github/workflows/ci.yml).

## What the MXCSR guard means for linking

The guard needs no separate link library, compiler flag, or C++ shim code. It is compiled into the Rust staticlib as inline `stmxcsr`/`ldmxcsr` assembly:

- On `x86_64`, the outermost FFI entry saves the host word and establishes Default MXCSR `0x1f80` before any Rust floating-point operation, including readers, option processing, and formatting.
- A drop guard restores the exact host word on every return and error path, including panic unwinding. Calls are serialized by a global lock.
- On non-`x86_64` targets the guard is a no-op and the invariance guarantee is unproven. Apple Silicon `arm64` is therefore in the no-guard category; an Intel `x86_64` macOS build would contain the guard, but neither macOS architecture was run here.
- The guarantee is deterministic guarded-Rust behavior under the tested nondefault states, not bug-for-bug parity with C++ reader behavior. Default-state oracle parity is a separate gate.

Sources: [FFI guard implementation](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/src/ffi.rs), [ADR 0005](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/docs/adr/0005-mxcsr-compat-boundary.md), [C++ shim](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/src/tangle_mesh_fem.cpp).

## Verification at the examined pin

Local verification on Debian 12, GCC 12.2.0, CMake 3.25.1, Ninja 1.11.1, Qt 6.4.2, and Rust 1.101.0:

- `cargo build -p meshew-capi --release`: passed; produced `target/release/libmeshew_capi.a` and `libmeshew_capi.so`.
- `cargo test -p meshew-capi`: 24 tests passed, 0 failed (10 unit, 11 compatibility-behavior, 3 header-mirror).
- The C++ shim round-trip against generated `age-pbc-base.fem`: all checks passed, including AGE and PBC reconstruction, status text, and clearing `outMesh` on failure.
- Direct header comparison: femm-qt and meshew-capi `tangle_mesh.h` were byte-identical.
- `nm`: all four C exports and the separately compiled C++ `tangle_mesh_fem` were global `T` symbols.
- A detached femm-qt worktree at `1b679081aafb62d54f6fd2c416eafbab4981590a`, patched only with `femm-qt-tangle-lib.patch` and configured against the examined meshew checkout: all 376 Release build steps passed. The resulting executables were `femm_gui`, `femm_headless`, `fkn`, `belasolv`, `hsolv`, `csolv`, and `lua4`. This was a compile/link verification, not a femm-qt test-suite or parity run.

GitHub Actions run [52642722919](https://github.com/mestrode/meshew/actions/runs/52642722919) for the same meshew commit reported all five checks successful: `quality`, `parity`, `capi-compat`, `shim-compat`, and `windows-smoke`. The CI `shim-compat` job builds the four solvers and `femm_headless` on Ubuntu; the local build above additionally covered `femm_gui` and `lua4`. No macOS build was run, and the Windows job is a smoke test rather than a full femm-qt CMake/Qt build.

Sources: [CI workflow](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/.github/workflows/ci.yml), [GitHub Actions run](https://github.com/mestrode/meshew/actions/runs/52642722919), [shim round-trip](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/tests/shim/roundtrip.cpp), [compat behavior tests](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/crates/meshew-capi/tests/compat_behavior.rs). Build and symbol results above are direct measurements in the research environment.

## Right pin today

Pin meshew commit `9b6292131cdcad8397d842eb44f43708f468a820` as of the research timestamp. It was `main` at [commit 9b62921](https://github.com/mestrode/meshew/commit/9b6292131cdcad8397d842eb44f43708f468a820), and all five checks in [run 52642722919](https://github.com/mestrode/meshew/actions/runs/52642722919) were green.

`git tag -l` returned no tags, and the compat guide says the published-tag numbering scheme is still pending; its current instruction is to pin a commit. Use the full SHA, not a floating `main` reference, because development is active and the crate promises no ABI stability across releases. Where that SHA lives in femm-qt and how CI checks it out remain integration-design decisions.

Sources: [meshew commit](https://github.com/mestrode/meshew/commit/9b6292131cdcad8397d842eb44f43708f468a820), [compat build guide](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/docs/compat-femm-qt.md), [ADR 0002](https://github.com/mestrode/meshew/blob/9b6292131cdcad8397d842eb44f43708f468a820/docs/adr/0002-compat-layer-contract.md), [Actions run](https://github.com/mestrode/meshew/actions/runs/52642722919). Tag and branch state were read directly from the cloned repository.

## Consequences for the map

- The meshew leg can omit vendored `tangle.cpp` and `float256.cpp` and does not need to publish `float256.h`; the fallback tangle leg still builds them. This is a coverage fact, not an implemented integration change.
- [Grilling: meshew integration design in femm-qt (CMake option, cargo wiring, pinning)](https://github.com/mestrode/femm-qt/issues/6) still owns option naming, cargo wiring, pin location, licensing/REUSE, and the macOS link approach.
- [Task: make meshew the default mesher, keep tangle as fallback, CI green](https://github.com/mestrode/femm-qt/issues/8) still owns the actual integration and the required macOS build verification, including native link flags and the non-`x86_64` MXCSR limitation.
- No additional wayfinder ticket is needed for these findings.
