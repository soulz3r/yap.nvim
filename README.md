# yap.nvim

A small Neovim toolkit for C/C++ project workflows. YAP handles project detection, build scripts, execution, output, compiler diagnostics, and an optional Telescope Projects integration without depending on another user's config namespace.

## Features

- Detect project roots from Git, shell build scripts, CMake, Meson, Make, Ninja, and common build metadata.
- Build using `build_all.bat`, `build.bat`, `build_all.sh`, or `build.sh`, with platform-aware priority.
- Confirm before running project clean scripts or targets, then rebuild when requested.
- Build and run the project executable from `bin/` or `build/bin/`, including generated engine/testbed executables.
- Select and run other executables from `bin/`.
- Parse quoted command-line arguments and keep per-project argument history.
- Persist the last executed project and executable across Neovim sessions.
- Show ANSI-colored process output in a floating window.
- Parse common GCC/Clang and MSVC diagnostics into the quickfix list.
- C/C++ helpers for switching source/header files, inserting includes, viewing project metadata, extracting definition stubs, generating struct initializers and C modules.
- Guided C23 project generator with Bash, CMake, and Make templates, destination-directory selection, and application-only or application + engine/testbed layouts (`:YapNewProject`).
- Read-only project inspection detects languages, all visible build-system markers, test suites, and available tools before proposing changes. Existing-project test setup is previewed and confirmed before files are created or build configuration is modified.
- Project-list management: manually add any directory, forget one project, clear the saved list, or prune missing project folders without deleting project files.
- Recent-aware project picker showing build system and last-opened date, with hidden project folders discovered automatically.
- Context-aware project actions shared by native and Telescope pickers; irrelevant build, test, debug, and CMake actions stay out of the way.
- `:YapHealth` diagnostics for Neovim, toolchain, optional integrations, registry, and current-project detection. `:YapInspect` displays detected project languages, build system, test systems, and available tools.
- Clone GitHub repositories from `owner/repo`, HTTPS, or SSH URLs into a chosen parent directory (`:YapClone`).
- Include deduplication and directory-based local include grouping, with automatic formatting before save.
- CMake configure/build/run/clean, target listing and CTest integration (`:YapCMake*`).
- clangd configuration and LLDB DAP with CodeLLDB fallback.
- Optional Telescope Projects integration with project actions and recent-project restoration.

## Installation

With lazy.nvim:

```lua
{
  "soulz3r/yap.nvim",
  config = function()
    require("yap").setup({
      projects_dir = vim.fn.expand("~/projects"),
      telescope = false,
      highlights = {
        normal = { fg = "#D3C6AA", bg = "NONE" },
        border = { fg = "#859289", bg = "NONE" },
        title = { fg = "#A7C080", bg = "NONE", bold = true },
        section_title = { fg = "#A7C080", bold = true },
        muted = { fg = "#859289" },
        success = { fg = "#A7C080" },
        warning = { fg = "#DBBC7F" },
        error = { fg = "#E67E80" },
      },
    })
  end,
}
```

Set `projects_dir` to your project directory. If omitted, YAP uses `PROJECTS_DIR`, `D:/config/projects` on Windows, or `~/projects` elsewhere. Telescope integration is disabled by default and adds no dependency to the core plugin. To enable it, set `telescope = true` and add both `nvim-telescope/telescope.nvim` and `nvim-telescope/telescope-project.nvim` to your lazy.nvim spec.

## Project configuration and tasks

YAP reads optional project metadata from `.yap/project.json`. The C23 generator creates this file automatically:

```json
{
  "version": 1,
  "name": "my-project",
  "language": "c",
  "standard": "c23",
  "build_system": "cmake",
  "build_directory": "build",
  "executable": "build/bin/my-project",
  "compiler": "clang",
  "debugger": "lldb-dap",
  "tasks": {
    "format": {
      "label": "Format C sources",
      "command": "clang-format",
      "args": ["-i", "src/main.c"]
    }
  }
}
```

The build system and build directory guide project detection; missing metadata falls back to automatic detection. Custom tasks use an executable plus an argument array, never shell-evaluated command strings. Task working directories must stay inside the project.

- `:YapTasks`: open only the built-in tasks supported by the current project, followed by project-defined tasks. The action palette also exposes project tasks.
- `:YapClone`: clone a GitHub repository into a selected directory; also available from the action palette.
- `:YapProjectsAdd [path]`: add the current directory or a supplied directory to the project list. Any directory can be registered, including notes/workspace folders without build files.
- `:YapProjectsClear`: clear the YAP project list; project folders remain untouched.
- `:YapProjectsPrune`: remove registry entries for folders that no longer exist.
- `:YapHealth`: inspect available build tools, optional integrations, the project registry, and current-project detection.
- In `<leader>pp`, press `gF` (or `<C-f>` in insert mode) to forget the selected project from YAP without deleting it.
- `:YapDebug` or `<leader>pd`: build the current project, then launch nvim-dap (when installed).
- `:YapTask format`: run a named custom task.
- `:YapTests`: choose a detected test system, then run all tests or select an individual CTest, Meson, Make, Bats, or Bash test.
- `:YapTest [filter]`: run the complete detected suite when no filter is supplied, or filter by CTest regular expression / Meson test name / Make target, or run one Bats or Bash test file.
- Existing projects are inspected for languages, build-system markers, test suites, and available tools. CTest is detected from registered CMake tests, Meson from `test()` declarations, Make from `test`, `check`, or `yap-test` targets, Bats from recursively discovered `*.bats` files, the Bash runner from `tests/bash/run.sh` plus `*.test.sh` files, and the generated C runner from `tests/run.sh`. Projects without a detected suite expose `Enable tests`. When an existing CMake project has C test files but no registered CTest suite, YAP detects test directories with one `main()` entry point and registers each directory as a separate executable instead of linking unrelated suites together. Put shared C test helpers in `tests/support/`. New C projects include a runnable sample suite by default; existing projects with discovered C suites do not get an extra sample runner just to enable testing. Bash projects can add Bats tests, a dependency-free Bash runner, integrate with an existing Meson or Make build, or explicitly introduce CMake/CTest. C projects retain CTest/Meson/Make integration and a standalone C runner. C++-only projects are not incorrectly offered a C compiler runner. YAP shows a change plan with file paths and a preview of the additions, then asks before applying it. Existing files are never overwritten, configuration edits are checked against their preview snapshot, and build targets are checked for collisions. CTest/Meson test execution configures and builds through the selected build system rather than accidentally invoking an unrelated shell build script.
- `:YapSymbols`: browse document symbols using LSP, with Tree-sitter fallback. Also available from the C/C++ action palette.

nvim-dap is optional. If it is not installed, YAP's project and build features continue to work. Disable the debugger integration with `dap = { enabled = false }`.

## Generated project modules

Generated CMake and Make projects use source discovery rules so new files created by `:CNewModule` are included on the next build. `:CNewModule` previews both files before creating either one, and `:CExtractDefinition` previews the source-file edit before applying it. Engine/testbed projects create new modules under `engine/include` and `engine/src`.

## CMake workflow

YAP includes project-aware CMake commands for C and C++ projects, including Noct-style projects that build an executable and register tests with CTest. Commands: `:YapCMakeConfigure`, `:YapCMakeBuild`, `:YapCMakeRun`, `:YapCMakeClean`, and `:YapCMakeTest`. `:YapCMakeTest` explicitly runs CTest, while `:YapCMakeTargets` lists targets after the build directory has been configured. Configure exports `compile_commands.json`; Ninja is preferred when installed. Projects using `find_package(fmt REQUIRED)` must have fmt installed through the system package manager.

## Colors

YAP exposes a `highlights` option in `setup()`. Each entry accepts the same highlight options as `vim.api.nvim_set_hl()`, including `fg`, `bg`, `bold`, `italic`, and `link`. Colors are reapplied after every `ColorScheme` event.

Available keys are `normal`, `border`, `title`, `section_title`, `muted`, `success`, `warning`, `error`, `command`, `path`, `phase`, `metadata`, and `diagnostic`. Omit any key to keep its default link to the corresponding Neovim highlight group. Use `bg = "NONE"` for transparent float content and borders.

The float uses the plugin-owned `YapFloatNormal`, `YapFloatBorder`, and `YapFloatTitle` groups, so its appearance can be customized without changing global Neovim highlights.

## Keymaps

YAP keeps its direct mappings intentionally small. Use the action palette for everything you do not need every day.

| Keymap | Action |
|---|---|
| `<leader>pa` | Open the contextual YAP action palette |
| `<leader>pp` | Browse projects |
| `<leader>pr` | Build and run the current project |
| `<leader>pb` | Build without running |
| `<leader>pt` | Discover and run project tests |
| `<leader>pd` | Build and debug with nvim-dap |
| `<leader>ps` | Stop the active project process |

The action palette is the central command surface. It groups actions by context and only shows what is relevant to the current project or buffer. It includes project generation and cloning, project-list management, clean/rebuild, executable and build-script selection, tasks, test setup, CMake operations, project inspection, C/C++ helpers, and extended LSP actions. In a project picker, selecting a project opens that project's own action list. The `:YapActions` and `:YapProjects` commands work without Telescope.

In C and C++ buffers, the palette exposes source/header switching, include insertion, path and working-directory helpers, formatting, module generation, definition extraction, struct initializers, and symbol browsing. When a language server is attached, it also exposes navigation, references, code actions, rename, formatting, symbols, and diagnostics.

YAP leaves Neovim's familiar LSP mappings in place: `gd`, `gD`, `gr`, `gi`, and `K`. No second set of leader-prefixed LSP aliases is added.

In a YAP output buffer, `<C-c>` stops the active process, `<leader>pq` opens parsed diagnostics, and `q` or `<Esc>` closes the output window. Project actions opened from a project picker remain bound to the selected project even when the current buffer belongs to another project.

Set `keymaps = false` to disable YAP's mappings while keeping its commands available. Disabling `tests`, `tasks`, `cmake`, or `dap` also removes the corresponding actions from the palette.

## Build conventions

YAP runs commands from the project root. Explicit shell build scripts take priority (Windows: `build_all.bat`, then `build.bat`; Unix: `build_all.sh`, then `build.sh`). Without a script, YAP detects `CMakeLists.txt` (configuring `build/` on first build), `meson.build` (configuring `build/` on first build), a root `GNUmakefile`, `makefile`, or `Makefile`, or a standalone `build.ninja` (at the project root or in `build/`). Clean uses the matching clean script, CMake clean target, Meson clean operation, Make clean target, or Ninja clean tool. Make builds use `-j` for portable parallel execution across GNU Make and BSD make.

Test execution is dispatched through independent test-system modules under `lua/yap/test_systems/`. CTest is used for registered CMake tests, Meson for registered Meson tests, Bats for projects containing `*.bats` files, and the generated C runner for projects with `tests/run.sh`. Generated build and test scripts select Clang, GCC, or `cc` instead of assuming Clang is installed. New C projects include a runnable sample suite under `tests/yap_example/`. CTest builds that sample separately from user suites; each direct child directory under `tests/` with exactly one `main()` is its own executable, and `tests/support/` contains shared helper sources. The standalone C runner follows the same one-entry-point-per-directory rule, so separate suites never get linked into one binary. Existing CMake projects with unregistered C suites can enable tests without generating a duplicate sample suite. CMake and Meson projects get native test registration, Make projects get a `test` target, while existing Make test targets are detected and run directly. The test picker refreshes CTest and Meson discovery asynchronously so project configuration and introspection do not freeze the editor, and always offers `Run all tests` alongside individual tests; when no Make target is selected, all detected `test`, `check`, and `yap-test` targets run in one Make invocation. Other projects can run `bash tests/run.sh`. Existing files are never overwritten. Bats must be installed separately and is never installed automatically.

YAP searches for executables in `bin/`, `build/bin/`, configuration-specific CMake output directories such as `build/bin/Debug/`, and the CMake build root. It prefers the project-named executable, then the generated `<project>_testbed` executable, and lets you choose when multiple executables are available.

## API and state

- `:CProjectInfo` shows project metadata.
- `:CSwitchHeader` switches source/header files.
- `require("yap").projects` exposes the project engine.
- `require("yap").project_registry` exposes persistent metadata.
- `require("yap").setup({ telescope = false })` initializes the core without Telescope.

YAP uses only `Yap*` highlight groups and stores state under `stdpath("state")/yap` and `stdpath("data")/yap`. Existing Soul project state and argument history are read as migration fallbacks.
