# Tangle consumption inventory and CI build prerequisites

Research for [Research: tangle consumption inventory and CI build prerequisites in femm-qt](https://github.com/mestrode/femm-qt/issues/3). Inventory base: `meshew` commit `1b679081aafb62d54f6fd2c416eafbab4981590a` (2026-12-30).

## Findings in brief

1. Femm-qt does not consume a C mesher ABI. It compiles against the C++ header `tangle/tangle_mesh.h`, calls one C++ function, `tangle_mesh_fem(const std::string&, Mesh&)`, and reads STL containers and struct fields directly from the caller-owned `Mesh`. A Rust `staticlib` exporting only C functions is not a drop-in replacement without a C++ wrapper or consumer rewrite.
2. There are exactly five direct `tangle_mesh_fem` call sites: one in each of the four solver paths and one wrapped call in `libfemm/script_callbacks.cpp`. The GUI has no direct tangle include or call; it receives a C-shaped `MeshDisplayData` callback from libfemm.
3. The consumed data surface is `Mesh.vertices`, `triangles`, `segments`, `edges`, `pbc_pairs`, and, for fkn only, `age_defs`. The other declared containers and most struct fields are not read outside `tangle/`.
4. `float256.h` is not included by any femm-qt consumer. `float256` is an implementation detail of `tangle.cpp`; `float128` is compiled from `float256.cpp` but is not used by current `tangle.cpp` code outside comments.
5. Qt is optional at configure time. A build without Qt succeeds but omits `femm_gui`, so CI for the map's "all targets" criterion must provision Qt 6 Widgets and explicitly assert that `femm_gui` exists.
6. A full Linux configure and build was verified on Debian 12 with GCC 12.2.0, CMake 3.25.1, Ninja 1.11.1, and Qt 6.4.2. All 377 build steps completed, including `femm_gui`, the four solvers, `femm_headless`, and `lua4`. No tests or parity checks were run.

Sources for the static findings: [tangle_mesh.h](../tangle/tangle_mesh.h#L18-L108), [tangle.cpp](../tangle/tangle.cpp#L5830-L5883), [top-level CMakeLists.txt](../CMakeLists.txt#L329-L364), [libfemm/script_callbacks.cpp](../libfemm/script_callbacks.cpp#L262-L371), and the call-site table below.

## Build and link wiring

`CMakeLists.txt` builds `tangle_lib` as a static library from `tangle/tangle.cpp` and `tangle/float256.cpp`. It publishes the whole `tangle/` directory as an include directory and defines `TANGLE_AS_LIBRARY` privately on that target. Every CLI solver links `tangle_lib` through `add_solver`; `libfemm` links it `PUBLIC`, which propagates it through `femm_ipc` to the GUI. There is no separate tangle executable in the CMake build.

`TANGLE_AS_LIBRARY` has exactly one source-code effect: it excludes the standalone CLI body and `main`/`wmain` between `tangle.cpp:5640` and `tangle.cpp:5824`. The library entry point at `tangle.cpp:5830` is outside that guard and is always compiled.

Sources: [CMakeLists.txt](../CMakeLists.txt#L338-L364), [CMakeLists.txt](../CMakeLists.txt#L380-L418), [libfemm/CMakeLists.txt](../libfemm/CMakeLists.txt#L43-L49), [ipc/CMakeLists.txt](../ipc/CMakeLists.txt#L1-L23), [gui/CMakeLists.txt](../gui/CMakeLists.txt#L1-L66), [tangle.cpp](../tangle/tangle.cpp#L5640-L5883).

## Direct call-site inventory

| Consumer | Call and input | What it does with the result |
| --- | --- | --- |
| fkn | `solvers/fkn/load_tangle_mesh.cpp:211`: `tangle_mesh_fem(inputBase + ".fem", tmesh)` | `tangle_mesh_and_load` propagates the status, then `LoadMeshFromTangle` converts vertices, PBC pairs, AGE definitions, triangles, segments, and edges into solver arrays. `solvers/fkn/main.cpp:92` calls this glue and maps status 2/3/4 to process exits 11/12/13. |
| belasolv | `solvers/belasolv/main.cpp:58`: full `PathName + ".fee"` | Calls `tangle_mesh_fem` directly, maps 2/3 to exits 11/12 and other failures to 13, then calls `LoadMeshFromTangle` at line 66. |
| hsolv | `solvers/hsolv/main.cpp:29`: full `PathName + ".feh"` | Same pattern as belasolv; conversion is in `solvers/hsolv/load_tangle_mesh.cpp`, with heat-flow document type and metre conversion factors. |
| csolv | `solvers/csolv/main.cpp:29`: full `PathName + ".fec"` | Same pattern as belasolv; its `load_tangle_mesh.cpp` is byte-identical to belasolv's at this revision. |
| libfemm | `libfemm/script_callbacks.cpp:269`: full absolute document filename | `meshWithReason` captures `std::cerr`, calls the mesher, and extracts the text from the first `Error:` onward. It is used by `createMeshForDocument` at line 313 and by the solver-error retry at line 650. |

`LoadMeshFromTangle` and `tangle_mesh_and_load` are femm-qt glue functions, not tangle API. Their signatures must either be preserved by an adapter or changed together with their callers.

The scripting path reaches `createMeshForDocument` through `libfemm/py_editor_common.h:270` (`mi_createmesh` and the corresponding other-physics bindings). The GUI registers `onMeshLoaded` at `gui/main.cpp:771`; libfemm converts the C++ `Mesh` into `MeshDisplayData` at `script_callbacks.cpp:343-372`, and the GUI reads only that C-shaped struct at `gui/main.cpp:123-132`.

Sources: [fkn/load_tangle_mesh.cpp](../solvers/fkn/load_tangle_mesh.cpp#L28-L214), [fkn/main.cpp](../solvers/fkn/main.cpp#L90-L103), [belasolv/main.cpp](../solvers/belasolv/main.cpp#L53-L68), [hsolv/main.cpp](../solvers/hsolv/main.cpp#L25-L35), [csolv/main.cpp](../solvers/csolv/main.cpp#L25-L35), [libfemm/script_callbacks.cpp](../libfemm/script_callbacks.cpp#L262-L371), [libfemm/script_callbacks.cpp](../libfemm/script_callbacks.cpp#L640-L655), [libfemm/py_editor_common.h](../libfemm/py_editor_common.h#L265-L276), [gui/main.cpp](../gui/main.cpp#L123-L132), [libfemm/script_callbacks.h](../libfemm/script_callbacks.h#L29-L39).

A repository-wide search at the inventory base found no other `tangle_mesh_fem` calls, no other `tangle_mesh.h` includes, and no `float256.h` include outside `tangle/tangle.cpp` and `tangle/float256.cpp`.

## Exact source-level replacement surface

### Entry point and status contract

The required function signature is:

```cpp
int tangle_mesh_fem(const std::string& inputBase, Mesh& outMesh);
```

Its observed contract is:

- Accept a full `.fem`, `.fee`, `.feh`, or `.fec` filename and honor that extension. If given a bare base, probe extensions in `.fem`, `.fee`, `.feh`, `.fec` order.
- Clear `outMesh` on entry. Every failure return leaves no stale mesh in the caller's object.
- Return 0 on success. Return 2 when no supported input filename can be resolved, notably a bare base with no matching file. Return 3 when `readFemFile` fails after a filename was selected, including open, read, and parse failures. Return 4 when the mesh pipeline fails. Status 1 (`TANGLE_ERR_USAGE`) and 5 (`TANGLE_ERR_OPTION`) belong to the excluded standalone CLI path.
- Emit useful failure text on `std::cerr`. libfemm depends on an `Error:` marker to recover the reason; solver frontends also expose mesher stderr in their logs.
- Preserve the numeric values, not only the enum names. `libfemm/script_callbacks.cpp:322-326` compares against literal 2, 3, and 4.

Sources: [tangle_mesh.h](../tangle/tangle_mesh.h#L93-L108), [tangle.cpp](../tangle/tangle.cpp#L5830-L5883), [libfemm/script_callbacks.cpp](../libfemm/script_callbacks.cpp#L262-L329), [fkn/main.cpp](../solvers/fkn/main.cpp#L92-L102).

### Data actually read outside tangle

All vertex, triangle, segment, edge, PBC, and AGE-ring indices are zero-based indices into `Mesh.vertices` unless noted otherwise.

| Type | Fields read | Consumers and required meaning |
| --- | --- | --- |
| `Mesh` | `vertices` | All four solver bridges and libfemm. Supplies node count, coordinates, and markers. |
| `Point` | `x`, `y`, `marker` | Coordinates are scaled by each solver's unit table. Marker decoding is solver-specific; see below. libfemm reads only `x` and `y`. |
| `Mesh` | `triangles` | All four solver bridges and libfemm. Supplies triangle count and connectivity. |
| `Triangle` | `v[0]`, `v[1]`, `v[2]`, `region_attrib` | `v` contains zero-based vertex indices. `region_attrib` is the 1-based block-label position; solvers subtract 1 and fall back to the default label when it is negative. libfemm maps undefined or `<None>` regions to display region 0. |
| `Mesh` | `segments` | All four solver bridges. Used to build an unordered endpoint-pair to marker map. |
| `Segment` | `v0`, `v1`, `marker` | Endpoints identify the segment edge. Negative markers carry boundary conditions; non-negative markers are skipped by the bridge. Split mesh edges must retain the appropriate input-segment marker or the lookup will not find them. |
| `Mesh` | `edges` | All four solver bridges. Each `std::pair<int,int>` supplies `first` and `second` vertex indices. The bridges iterate these edges to assign segment markers to element edges, so required boundary edges must be present. |
| `Mesh` | `pbc_pairs` | All four solver bridges. |
| `PBCNodePair` | `node_a`, `node_b`, `type` | Copied to solver `CCommonPoint.x`, `.y`, and `.t`. Type is 0 for periodic and 1 for anti-periodic. |
| `Mesh` | `age_defs` | fkn only. |
| `AGEDef` | `name`, `format`, `innerAngle`, `outerAngle`, `ri`, `ro`, `totalArcLength`, `cx`, `cy`, `n`, `innerNodes`, `outerNodes` | fkn copies all of these into its air-gap element. Both ring vectors must contain exactly `n` entries; their values index `Mesh.vertices`. Ring coordinates and `cx`/`cy` must use the same problem units. |

Sources: [tangle_mesh.h](../tangle/tangle_mesh.h#L18-L90), [fkn/load_tangle_mesh.cpp](../solvers/fkn/load_tangle_mesh.cpp#L33-L202), [belasolv/load_tangle_mesh.cpp](../solvers/belasolv/load_tangle_mesh.cpp#L34-L162), [hsolv/load_tangle_mesh.cpp](../solvers/hsolv/load_tangle_mesh.cpp#L34-L162), [csolv/load_tangle_mesh.cpp](../solvers/csolv/load_tangle_mesh.cpp#L34-L162), [libfemm/script_callbacks.cpp](../libfemm/script_callbacks.cpp#L341-L372).

### Marker and region encodings are behavioral API

The bridges do not treat markers as opaque integers:

- fkn vertices: `marker > 1` means `bc = marker - 2`; otherwise `bc = -1`. fkn segments: a negative marker decodes as `bc = -(marker + 2)`.
- belasolv, hsolv, and csolv vertices: for `marker > 1`, the low 16 bits encode `bc + 2` and the upper bits encode `conductor + 1` (`bc = (marker & 0xffff) - 2`, `InConductor = (marker >> 16) - 1`, with negative results clamped to -1). Values 0 and 1 mean no BC/conductor.
- belasolv, hsolv, and csolv segments: for a negative marker, `m = -marker`; the low 16 bits of `m` encode `bc + 2`, and the upper bits encode `conductor + 1`. The conductor is assigned to both endpoint nodes and the BC to incident element edges.
- Triangle `region_attrib` is 1-based. Solver bridges subtract 1 and use the document's default block label if the result is negative. libfemm preserves positive region attributes for display but changes undefined/`<None>` regions to 0.

A replacement that returns the right triangles with different marker or region numbering will compile but solve incorrectly.

Sources: [fkn/load_tangle_mesh.cpp](../solvers/fkn/load_tangle_mesh.cpp#L37-L43), [fkn/load_tangle_mesh.cpp](../solvers/fkn/load_tangle_mesh.cpp#L114-L190), [belasolv/load_tangle_mesh.cpp](../solvers/belasolv/load_tangle_mesh.cpp#L39-L51), [belasolv/load_tangle_mesh.cpp](../solvers/belasolv/load_tangle_mesh.cpp#L65-L156), [libfemm/script_callbacks.cpp](../libfemm/script_callbacks.cpp#L353-L369).

### Declared but unused outside tangle

No consumer outside `tangle/` reads the following at this revision:

- `Point.id`, `attribs`, `lfs`.
- `Triangle.neighbors`, `region_max_area`, `marker`, `generation`.
- `Segment.lfs`, `pbc_type`, `no_split`, `pbc_side`, `pbc_partner`.
- `Mesh.holes`, `regions`, `edge_boundary`, `pbc_twin`, `pbc_node_type`, `pbc_defs`.
- `Hole`, `Region`, and `PBCDef` fields.
- `Mesh.rebuildAdjacency`, `locateTriangle`, and `hasEdge`.

This is a source-level minimum, not permission to change the existing binary layout. The current function receives a caller-allocated C++ `Mesh&`; a binary-compatible replacement must match the complete class layout and C++ standard-library ABI. A source-level replacement compiled with a new header can omit unused fields only if every consumer and the wrapper are rebuilt together and no hidden consumer is introduced.

Object-file inspection after the verified Linux build found exactly one undefined tangle-related symbol in each inspected consumer object: the C++ `tangle_mesh_fem(std::string const&, Mesh&)` function. No consumer object referenced `Mesh::rebuildAdjacency`, `locateTriangle`, `hasEdge`, `float256`, or `float128`.

## float256 inventory

`float256.h` declares `float256` and `float128`, their constructors, and arithmetic operators. Only `tangle.cpp` includes that header among tangle consumers; `float256.cpp` includes its own header.

Current `tangle.cpp` uses `float256` in three predicate paths:

- `orient2d_xy` at lines 274-293.
- `orient2d` at lines 305-327.
- `inCircle` at lines 347-362.

Those paths use construction from `double`, subtraction, multiplication, addition, and the public `.hi` member. `float128` appears only in comments in current `tangle.cpp`; its definitions are still compiled because `float256.cpp` is part of `tangle_lib`.

Therefore a whole-mesher replacement does not need to export `float256` or `float128` symbols to femm-qt. A partial replacement that retains `tangle.cpp` must retain the `float256` implementation and predicate behavior. Numerical predicate parity is a separate verification question, not a header-only concern.

Sources: [float256.h](../tangle/float256.h#L25-L80), [tangle.cpp](../tangle/tangle.cpp#L70-L70), [tangle.cpp](../tangle/tangle.cpp#L274-L362), [float256.cpp](../tangle/float256.cpp#L279-L406), [float256.cpp](../tangle/float256.cpp#L584-L705), [CMakeLists.txt](../CMakeLists.txt#L338-L346).

## Configure and build prerequisites

### Common requirements

- CMake 3.20 or newer; the project enables both C and C++ and requires C++17.
- A C compiler and C++ compiler, Ninja for the documented build path, and Threads. Git is optional: `cmake/BuildInfo.cmake` falls back to build number 0 when neither a `BUILD_NUMBER` file nor usable Git metadata exists.
- Qt 6 with the Widgets component for `femm_gui`. CMake requests `Qt6 COMPONENTS Widgets` without a minimum version and without `REQUIRED`.
- No system MicroPython, LAPACK, Lua, OpenMP, or bdwgc installation is referenced by the normal CMake path; those sources are vendored. Python is needed for the optional MicroPython regeneration target, not for the ordinary compile path. The full macOS packaging script separately requires `python3` for notice generation.

Sources: [CMakeLists.txt](../CMakeLists.txt#L1-L23), [CMakeLists.txt](../CMakeLists.txt#L26-L36), [CMakeLists.txt](../CMakeLists.txt#L77-L100), [CMakeLists.txt](../CMakeLists.txt#L310-L336), [cmake/BuildInfo.cmake](../cmake/BuildInfo.cmake#L14-L48), [gui/CMakeLists.txt](../gui/CMakeLists.txt#L1-L66), [macos_build.sh](../macos_build.sh#L651-L705).

### The optional-Qt trap

`find_package(Qt6 COMPONENTS Widgets QUIET)` only adds `gui/` when Qt is found. Otherwise configuration prints `Qt6 not found — building headless only` and continues successfully. A CI job that merely runs configure and `ninja` can therefore be green while omitting the GUI.

For the map's all-targets criterion, the job must both provide Qt 6 Widgets and check for the `femm_gui` target/artifact. This is a verification requirement, not a decision about workflow shape.

Source: [CMakeLists.txt](../CMakeLists.txt#L329-L336). The headless-only configure was also reproduced during this research before Qt was installed.

### Linux

The repository guide targets Ubuntu 24.04 and documents:

```sh
sudo apt install build-essential cmake ninja-build git
sudo apt install qt6-base-dev libqt6widgets6
```

It says Ubuntu 24.04 provides Qt 6.4 or later. It also documents `libgl1-mesa-dev libglu1-mesa-dev` as a troubleshooting install for minimal systems missing OpenGL headers. Fedora and Arch package equivalents are listed in the same guide.

Verified during this research on Debian 12 (bookworm), using the base commit above:

- Toolchain: GCC/G++ 12.2.0, CMake 3.25.1, Ninja 1.11.1, Git, Qt 6.4.2.
- Packages installed for the verification: `qt6-base-dev`, `libqt6widgets6`, `libgl1-mesa-dev`, `libglu1-mesa-dev`, and `qmake6`; the base environment already contained the compiler, CMake, Ninja, and Git. This is the verified set, not a claim about the smallest possible package set.
- Commands: `cmake -S . -B /tmp/femm-qt-full-build -G Ninja -DCMAKE_BUILD_TYPE=Release` followed by `cmake --build /tmp/femm-qt-full-build --parallel 2`.
- Result: configure found OpenGL and Qt6; all 377 Ninja steps succeeded. Compiled executables were `femm_gui`, `femm_headless`, `fkn`, `belasolv`, `hsolv`, `csolv`, and `lua4`. The default build also staged `femm-lua.sh`, material libraries, and Python assets.

Sources: [docs/linux-build.tex](../docs/linux-build.tex#L29-L80), [docs/linux-build.tex](../docs/linux-build.tex#L403-L437), [linux_build.sh](../linux_build.sh#L55-L95). Build result: direct verification in the research environment; no test suite was run.

### macOS

No macOS build was run during this research. The following comes from the authoritative script and build guide.

Documented prerequisites are Xcode Command Line Tools (`clang++`, Git, system headers), CMake and Ninja (`brew install cmake ninja`), and Qt 6. The guide uses `brew install qt@6` and passes `$(brew --prefix qt@6)` as `CMAKE_PREFIX_PATH`.

`macos_build.sh` supports two Qt provisioning routes:

- Official qt.io binaries under `~/Qt/<version>/macos`, installed interactively or with `aqt`; the script's current example is `aqt install-qt mac desktop 6.11.3 clang_64 -O ~/Qt`. It selects the newest matching directory with `bin/macdeployqt`.
- Homebrew `qt@6` or `qt`, found through `brew --prefix`.

`FEMM_QT=official|homebrew`, `FEMM_QT_PREFIX`, and `FEMM_MACOS_MIN` override the automatic choices. The script reads the Qt version with `qmake` and Qt's minimum macOS from QtCore with `otool`. It sets the deployment target to the higher of Qt's floor and femm-qt's own 13.3 floor, unless `FEMM_MACOS_MIN` overrides it. The script comments identify Qt 6.11's floor as macOS 14.0. The 13.3 code floor remains relevant after a tangle replacement because `common/complex.cpp` also uses the cited `std::to_chars` functionality.

For a plain configure/build, the essential path is CMake, Ninja, Apple Clang, Qt 6 Widgets, and a valid `CMAKE_PREFIX_PATH`; `macdeployqt`, signing, and notarization belong to the later bundle path. If `FEMM_MACOS_MIN` and `CMAKE_OSX_DEPLOYMENT_TARGET` are both unset, `gui/CMakeLists.txt` falls back to the host version from `sw_vers` for the bundle plist.

Sources: [docs/macos-build.tex](../docs/macos-build.tex#L29-L80), [docs/macos-build.tex](../docs/macos-build.tex#L389-L429), [macos_build.sh](../macos_build.sh#L42-L155), [gui/CMakeLists.txt](../gui/CMakeLists.txt#L68-L96).

### What "all targets" means in the current default build

The default Ninja build produces seven compiled executables on Linux and macOS: `femm_gui` (only when Qt is present), `femm_headless`, `fkn`, `belasolv`, `hsolv`, `csolv`, and `lua` with output name `lua4`. It also runs `ALL` custom targets that stage Python/PyBridge files, material libraries, and the Lua client. The older guides' overview lists six executables and omits `lua4`; the CMake install comment and the verified build include it.

Sources: [CMakeLists.txt](../CMakeLists.txt#L324-L327), [CMakeLists.txt](../CMakeLists.txt#L380-L418), [CMakeLists.txt](../CMakeLists.txt#L449-L463), [ipc/CMakeLists.txt](../ipc/CMakeLists.txt#L15-L34), [lua/CMakeLists.txt](../lua/CMakeLists.txt#L46-L92), [libfemm/CMakeLists.txt](../libfemm/CMakeLists.txt#L85-L224), [docs/linux-build.tex](../docs/linux-build.tex#L31-L44), [docs/macos-build.tex](../docs/macos-build.tex#L31-L44).

## What the build scripts do

### `linux_build.sh`

The script supports `clean`, `install`, and `uninstall`. For a normal build it checks `cmake`, `ninja`, and `g++`, configures `build/` with Ninja and `CMAKE_BUILD_TYPE=Release`, runs `ninja`, copies material libraries and the Lua client assets into `build/bin`, copies `manual/manual.pdf` when present, and marks `femm-lua.sh` executable. CMake now also stages material libraries, Python assets, and Lua client files through `ALL` targets, so parts of the script's copy work duplicate existing staging.

Source: [linux_build.sh](../linux_build.sh#L1-L95), [libfemm/CMakeLists.txt](../libfemm/CMakeLists.txt#L85-L224), [lua/CMakeLists.txt](../lua/CMakeLists.txt#L94-L122).

### `macos_build.sh`

The configure/build portion checks CMake and Ninja, sources the signing configuration, locates Qt, computes the deployment target, resets cached Qt paths when the Qt prefix changes, configures Ninja Release with `CMAKE_PREFIX_PATH`, `CMAKE_OSX_DEPLOYMENT_TARGET`, and `FEMM_MACOS_MIN`, then runs `ninja`.

The remaining roughly 840 lines are bundle/release work, not compilation: `macdeployqt`; copying solvers, headless engine, and `lua4` into the app; pruning plugins/frameworks; architecture thinning; staging material libraries, manual, Lua, examples, bindings, Python assets, and licenses; generating Qt and non-Qt notices with Python; auditing bundle references, minimum macOS, and architectures; ad-hoc or Developer ID signing; optional notarization and stapling; removing loose binaries; and re-stamping bundle copies. With no signing environment variables, the default is an ad-hoc signature. `FEMM_SIGN_ID` selects Developer ID and `FEMM_NOTARY_PROFILE` enables notarization.

Sources: [macos_build.sh](../macos_build.sh#L137-L174), [macos_build.sh](../macos_build.sh#L254-L285), [macos_build.sh](../macos_build.sh#L499-L705), [macos_build.sh](../macos_build.sh#L743-L992), [packaging/macos_sign.sh](../packaging/macos_sign.sh#L1-L80).

## Consequences for the dependent tickets

These are facts for [Research: meshew-capi ABI coverage and staticlib build mechanics](https://github.com/mestrode/femm-qt/issues/4), [Grilling: baseline ci.yaml design (tangle, Linux + macOS)](https://github.com/mestrode/femm-qt/issues/5), and [Grilling: meshew integration design in femm-qt (CMake option, cargo wiring, pinning)](https://github.com/mestrode/femm-qt/issues/6), not additional decisions made by this research ticket:

- [Research: meshew-capi ABI coverage and staticlib build mechanics](https://github.com/mestrode/femm-qt/issues/4) must compare meshew-capi against a C++ `std::string`/`Mesh&` consumer boundary, not merely against a list of C function names. It should identify the wrapper or consumer adaptation needed for STL data, status text, and marker/region semantics.
- [Grilling: baseline ci.yaml design (tangle, Linux + macOS)](https://github.com/mestrode/femm-qt/issues/5) can choose native CMake steps or script reuse with the explicit constraint that Qt-less headless success does not satisfy the map. Linux script reuse is short; macOS script reuse includes bundle signing and release packaging beyond the map's green criterion.
- [Grilling: meshew integration design in femm-qt (CMake option, cargo wiring, pinning)](https://github.com/mestrode/femm-qt/issues/6) must preserve the consumed C++ data and encoding contracts or change all bridges together. `float256` is not an external femm-qt header requirement, but predicate behavior remains relevant to meshing correctness.
- No new wayfinder ticket is required by these findings: the C++-versus-C ABI adaptation, CI workflow shape, pin mechanism, fallback option, and float256 fate already belong to those three tickets.
