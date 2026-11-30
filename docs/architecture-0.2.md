# YAP 0.2 Architecture and Implementation Plan

## Goals

YAP remains a focused C/C++ project toolkit for Neovim. The 0.2 work improves reliability and project awareness without becoming a general-purpose IDE framework. The work is additive: preserve existing commands, keymaps, registry data, generated-project conventions, and the floating output UI wherever practical.

## Constraints

- Neovim 0.11+ is the baseline; CI also exercises Neovim nightly.
- Core setup must work without Telescope, nvim-dap, cmp-nvim-lsp, clangd, CMake, Meson, Make, Ninja, or a Tree-sitter parser installed.
- Build and task commands use argv arrays. User-provided arguments are never concatenated into shell commands.
- Keep state under Neovim state/data directories or inside the project.
- Keep Windows and Unix path/command behavior explicit.
- Preserve existing public modules and commands.

## Target module boundaries

```text
lua/yap/
  init.lua                 public API and feature initialization
  config.lua               defaults and option normalization
  project_config.lua       validated .yap/project.json persistence
  project_registry.lua     cross-session recent-project metadata
  projects.lua             project discovery and build/run/clean orchestration
  tasks.lua                built-in and project-defined task selection
  tests.lua                test discovery and execution adapters
  symbols.lua              document-symbol navigation (LSP, Tree-sitter fallback)
  builders/                build command adapters, migrated incrementally
  c/                       existing C/C++ helpers, migrated incrementally
  dap.lua                  optional nvim-dap integration
  cmake.lua                compatibility command facade
  ui.lua                   floating output and display primitives
```

This is a target boundary, not a mandate to move every existing file in one release. `projects.lua` remains the orchestrator until adapters have parity and tests.

## Project configuration

A project may opt into a checked-in `.yap/project.json`:

```json
{
  "version": 1,
  "name": "example",
  "language": "c",
  "standard": "c23",
  "build_system": "cmake",
  "build_directory": "build",
  "executable": "build/bin/example",
  "compiler": "clang",
  "debugger": "lldb"
}
```

All fields except `version` are optional. Automatic detection remains the fallback. Unknown fields are preserved when updating metadata. Configuration is validated before use.

## Task model

Tasks are named argv-based commands. A task may define `command`, `args`, `cwd`, and `env`. No shell expansion is implied. Built-in tasks delegate to existing YAP project operations. Custom task working directories are resolved relative to the project root and normalized before execution.

## Test model

- Unit tests cover argument parsing, project configuration validation/round trips, include formatting, task validation, and build command helpers where separable.
- Integration tests generate each supported project template and compile it with available toolchains.
- CI runs headless Neovim tests on Linux and Windows, plus full Lua syntax checks.
- Optional integrations are tested absent to ensure core setup does not require them.

## Rollout

1. Establish a development branch, design record, headless tests, and CI.
2. Fix optional dependency initialization, live process output, C/C++ filetype coverage, and generated module source discovery.
3. Add project configuration and a safe task runner.
4. Consolidate CMake commands onto the project engine; add test discovery/execution.
5. Add symbol navigation with LSP-first and Tree-sitter fallback.
6. Improve DAP configuration using project metadata while keeping DAP optional.
7. Migrate builder internals behind adapters only after parity tests exist.

## Non-goals

- Reimplement LSP, completion, debugging UI, or file navigation.
- Automatically install dependencies.
- Execute task strings through a shell.
- Replace the current UI system during the reliability pass.
