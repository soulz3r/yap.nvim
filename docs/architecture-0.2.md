# YAP architecture

## Product boundary

YAP is a focused Neovim project workflow. Its responsibilities are:

- Discover and manage project directories.
- Detect supported build systems and run build commands.
- Select and launch project executables.
- Discover and run existing test systems.
- Generate C projects and add test scaffolding safely.
- Configure, build, run, clean, and test CMake projects.
- Clone repositories.
- Display and manage project process output.

YAP does not implement LSP, completion, document symbols, formatting, debugging, or Git workflow management. Git is used only by the clone operation.

## Runtime flow

```text
init.lua
  ├── config.lua
  ├── actions.lua
  │    ├── project_discovery.lua
  │    ├── project_inspection.lua
  │    ├── project_registry.lua
  │    └── projects.lua
  │         └── project_output.lua
  ├── tests.lua
  │    └── test_systems/
  ├── c_project.lua
  │    ├── change_plan.lua
  │    └── project_location.lua
  ├── cmake.lua
  ├── clone.lua
  │    └── project_location.lua
  ├── health.lua
  └── ui.lua

Required picker presentation:
  telescope.lua ──> actions.lua / projects.lua
```

## Module ownership

| Module | Responsibility |
|---|---|
| `init.lua` | Public API, configuration, command and feature initialization |
| `config.lua` | Default project directory and configuration values |
| `actions.lua` | Action palette, project actions, and shared workflow callbacks |
| `telescope.lua` | Required Telescope action and project pickers |
| `projects.lua` | Project root resolution, build/run orchestration, process lifecycle, and executable discovery |
| `project_output.lua` | Floating process output, ANSI rendering, diagnostics, and output formatting |
| `project_discovery.lua` | Find project directories in the configured projects folder |
| `project_inspection.lua` | Read-only summary of languages, build systems, test systems, and required tools |
| `project_registry.lua` | Persistent recent-project metadata |
| `project_config.lua` | Validated per-project `.yap/project.json` configuration |
| `project_location.lua` | Shared destination-directory selection for project creation and cloning |
| `makefile.lua` | Locate conventional Makefile names |
| `clean.lua` | Determine whether a project has a supported clean operation |
| `cmake.lua` | Explicit CMake command facade |
| `tests.lua` | Public test command interface |
| `test_systems/` | Detection, discovery, and execution adapters for supported test systems |
| `c_project.lua` | C project templates and generation workflow |
| `change_plan.lua` | Validate, preview, and safely apply project file changes |
| `clone.lua` | Git-based repository cloning |
| `ui.lua` | Shared floating-window primitives and UI configuration |
| `health.lua` | Dependency and configuration checks |

## Design rules

1. **One workflow implementation.** Telescope and native UI are presentation layers. They must not independently reimplement build, run, test, or project-management behavior.
2. **Keep project orchestration cohesive.** `projects.lua` owns project build/run orchestration and process lifecycle; output rendering belongs to `project_output.lua`.
3. **Treat project files as user-owned.** Generated changes must be previewed, validated, and restricted to YAP-managed sections. Never silently overwrite unrelated files.
4. **Keep generated CTest source lists explicit.** YAP discovers source files before generating CMake registration. Generated CMake must not recursively glob test sources at configure time.
5. **Keep test suites independent.** Separate test runners must remain separate executables so their `main()` functions and helper symbols do not collide.
6. **Preserve existing project metadata.** Migrations must be deliberate and covered by tests. Do not remove compatibility code merely because it looks old.
7. **Keep the picker dependency explicit.** Telescope and telescope-project are required for setup; external compilers and build tools remain optional until a project action needs them.
8. **Keep commands safe.** Execute programs using argv arrays. Do not concatenate user input into shell commands.
9. **Support Windows and Unix.** Normalize paths and handle platform-specific executables explicitly.

## Validation

- Run the headless Plenary test suite.
- Run Lua syntax checks for every Lua file.
- Exercise generated CMake projects with and without test directories.
- Verify independent test suites configure, build, and run separately.
- Verify existing user CTest registrations survive enable/refresh operations.
- Verify setup fails clearly when Telescope or telescope-project is missing.
- Keep CI coverage on Linux, Windows, and Neovim nightly.
