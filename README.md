# yap.nvim

A focused Neovim project workflow for building, running, and testing C/C++ projects. YAP handles project discovery, build systems, executable selection, test suites, and process output. It does not provide editor/LSP features or debugging integrations.

[Release history](CHANGELOG.md)

## Features

- Detect project roots and build systems: shell scripts, CMake, Meson, Make, and Ninja.
- Build projects and build-and-run their executables.
- Select and run an existing executable, with remembered command-line arguments.
- Clean and rebuild with confirmation before potentially destructive clean commands.
- Run existing tests through CTest, Meson, Make, Bats, or the standalone Bash runner.
- Enable tests in existing projects and add independent C test suites without combining unrelated `main()` functions.
- Generate a C23 project with Bash, CMake, or Make templates, including an optional sample test suite.
- Manage project folders, clone GitHub repositories, and inspect detected build/test configuration.
- No Git workflow integration: YAP does not expose status, staging, commits, branches, diffs, or other Git operations. Git is used only by the clone action.
- Display process output in a floating window and stop running processes.
- Telescope-backed action and project pickers are a required part of the interface.
- Optional native CMake configure/build/run/clean/CTest actions.

## Installation

YAP requires Neovim 0.11 or newer.

With lazy.nvim:

```lua
{
  "soulz3r/yap.nvim",
  dependencies = {
    "nvim-telescope/telescope.nvim",
    "nvim-telescope/telescope-project.nvim",
  },
  config = function()
    require("yap").setup({
      projects_dir = vim.fn.expand("~/projects"),
    })
  end,
}
```

Telescope and `telescope-project.nvim` are required. YAP uses them for its action palette and project pickers; there is no native-picker fallback or `telescope` toggle. Set `projects_dir` to your preferred project directory. If omitted, YAP uses `PROJECTS_DIR`, `D:/config/projects` on Windows, or `~/projects` elsewhere.

## Keymaps

YAP keeps the everyday workflow small:

| Keymap | Action |
|---|---|
| `<leader>pa` | Open the YAP action palette |
| `<leader>pp` | Open the YAP project picker |
| `<leader>pr` | Build and run |
| `<leader>pb` | Build only |
| `<leader>pt` | Open project tests |
| `<leader>ps` | Stop the active process |

The action palette contains project generation and cloning, project-list management, and current-project actions. Choose a project to open its contextual actions, including configure/build/run/test/clean, executable and build-script selection, project inspection, and forgetting the project without deleting its files. Project pickers use Telescope's standard navigation and selection keys; YAP adds no extra picker-local shortcuts. A successful CMake configuration returns you to the project's action picker so you can continue immediately.

Set `keymaps = false` to disable YAP's mappings while keeping commands available.

## Commands

- `:YapActions`: open the action palette.
- `:YapProjects`: open the project picker.
- `:YapProjectsAdd [path]`: register a project directory.
- `:YapNewProject`: generate a C project.
- `:YapClone`: clone a GitHub repository. Git is only used for this command.
- `:YapTests`: choose a detected test system and run tests.
- `:YapTest [filter]`: run all tests or filter the selected test system.
- `:YapCMakeConfigure`, `:YapCMakeBuild`, `:YapCMakeRun`, `:YapCMakeClean`, `:YapCMakeTest`: explicit CMake workflow commands.
- `:YapInspect`: inspect detected build systems, test systems, and available tools.
- `:YapHealth`: check required picker dependencies and optional build/test tools.
- `:YapProjectsClear`: clear saved project entries without deleting project folders.
- `:YapProjectsPrune`: remove entries for missing project folders.

## Project tests

YAP detects registered CTest and Meson tests, Make test targets, Bats files, and the standalone Bash test runner. Existing C test directories are registered as separate executables when they contain one `main()` entry point. Shared C test helpers belong in `tests/support/`. This avoids linking unrelated test suites together and producing duplicate symbols.

When no test suite is detected, the project action palette offers `Enable tests` for supported C and Bash projects. When suites already exist, it offers `Add another test suite`. YAP previews proposed file and build-system changes and asks before applying them. Existing files are not overwritten.

New generated C projects include a runnable sample test suite. For CMake projects, CTest is used to configure, build, and run the registered tests. Make and Meson projects use their native test workflows. Bats is detected but must be installed separately.

## Build conventions

YAP runs build commands from the project root. Explicit shell build scripts take priority. Without a script, it detects CMake, Meson, Make, or Ninja. Clean operations use the matching clean script or build-system target and always require confirmation.

Executables are searched in common output directories such as `bin/`, `build/bin/`, and CMake configuration-specific output folders. YAP prefers the project-named executable and prompts when multiple candidates are available.

## Project configuration

Optional metadata can live in `.yap/project.json`:

```json
{
  "version": 1,
  "name": "my-project",
  "language": "c",
  "standard": "c23",
  "build_system": "cmake",
  "build_directory": "build",
  "executable": "build/bin/my-project"
}
```

The detected build system is used when metadata is absent. Project-specific test systems are discovered independently, so a project does not need to use a particular build system to run tests.

## Scope

YAP is intentionally limited to project workflows: **configure, build, run, test, clean, clone, and manage projects**. Git support is limited to cloning repositories. It does not configure language servers, provide LSP keymaps or symbol browsing, format source files, or integrate with DAP/debuggers.
