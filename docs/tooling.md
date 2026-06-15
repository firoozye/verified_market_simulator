# Tooling

## Formatting

Use Ruff which lints and formats according to configuration in [pyproject.toml](../pyproject.toml)

### VS Code

For VSC, there exist the [Ruff extension](../.vscode/extensions.json) which implements linting and formatting within the editor. 
Configuration in [settings.json](../.vscode/settings.json) automatically enables format and organise imports on save.

### Precommit hook

[.pre-commit-config.yaml](../.pre-commit-config.yaml) implements a hook that runs the linter and formatter on all files changed before committing.

To activate, first install pre-commit. 

```
sudo pacman -S pre-commit
// or 
sudo apt install pre-commit
```

Then install the hook from the root directory of the repository.

```
pre-commit install
```

Automatically installed by flake for nix users.

## Type-checking

BasedPyright is recommended.

### VS Code

An [extension](../.vscode/extensions.json) exists.

### Precommit hook

A precommit hook is not implemented at current but may be done in the future.