# Changelog

All notable changes to YAP are documented here.

## [Unreleased]

### Fixed
- Use Neovim 0.13's `buf` option for buffer-local keymaps.
- Preserve symlink-aware discovery for CTest, Meson, Bash, and Bats test files.

### Tests
- Add Neovim 0.13.0 to the CI compatibility matrix.
- Cover symlinked C sources in YAP-managed CTest suites.

## [0.0.2] - 2026-12-02

### Added
- C project generation with application and engine/testbed layouts using Bash, CMake, or Make.
- Project discovery, recent-project management, project inspection, and GitHub repository cloning.
- Native CMake configure, build, run, clean, and CTest commands.
- Test-system discovery and execution for CTest, Meson, Make, Bats, and standalone Bash runners.
- Guided test setup for existing projects, including independent C test executables and shared test support files.
- A Telescope-backed action palette and project picker with a focused set of six global mappings.

### Improved
- Reduced YAP to a focused project workflow: configure, build, run, test, clean, clone, and manage projects.
- Made Telescope and telescope-project explicit required dependencies instead of maintaining a second picker implementation.
- Added project metadata validation, safer project-file change plans, and confirmation for destructive clean operations.
- Made CTest setup idempotent, migrated legacy YAP-managed registrations, and preserved user-owned CMake/CTest content.
- Kept test source lists explicit while retaining recursive discovery for production source files.
- Separated process-output rendering from project build/run orchestration.
- Improved Windows and Unix path handling and cross-platform test coverage.

## [0.0.1] - 2026-11-10

### Added
- Initial C/C++ project build, run, clean, and executable-selection workflows.
- Shell build-script support on Windows and Unix.
- Process output, execution history, compiler diagnostics, and quickfix integration.
