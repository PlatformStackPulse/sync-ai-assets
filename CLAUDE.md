# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository status

This repository (`PlatformStackPulse/sync-ai-assets`) is currently a skeleton. The only
tracked content is `README.md`, which documents local workstation setup (shell tooling and
fonts) — not application code. There is no build system, dependency manifest, test suite, or
source tree yet.

When asked to add code here, there are no existing conventions to match — establish the
project structure deliberately and update this file as the architecture takes shape.

## README content

`README.md` covers workstation bootstrapping:

- Install the Powerlevel10k zsh theme and fonts: https://github.com/romkatv/powerlevel10k#installation
- Install CLI tooling on macOS:
  ```bash
  brew install eza bat fzf ripgrep zoxide btop zsh-autosuggestions zsh-syntax-highlighting
  ```

## Intent

The repository name ("sync-ai-assets") suggests it is intended to hold or synchronize AI
assets. The concrete purpose, structure, and tooling have not been committed yet — confirm the
intended direction before scaffolding, rather than assuming a stack.
