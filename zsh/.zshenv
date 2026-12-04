# ~/.zshenv: sourced for ALL zsh invocations (interactive, login, scripts)
# Keep this file minimal: only set things every shell instance needs.

# Tell Ubuntu's /etc/zsh/zshrc not to call compinit; Oh My Zsh handles it.
# Without this, compinit runs twice: once from /etc/zsh/zshrc and once from OMZ,
# which can break plugin hook registration (fast-syntax-highlighting, fzf-tab).
skip_global_compinit=1


# direnv for ALL shells (interactive & non-interactive like Claude Code, Cursor, scripts)
# - export: loads .envrc for the initial CWD immediately
# - hook: registers chpwd so cd triggers .envrc loading (e.g. GH_TOKEN per-directory)
# The interactive hook in .zshrc is redundant but harmless (direnv deduplicates).
if command -v direnv &>/dev/null; then
  eval "$(direnv export zsh 2>/dev/null)"
  eval "$(direnv hook zsh)"
fi

# Java for ALL shells (interactive & non-interactive like Claude Code, Cursor, scripts).
# Source of truth is sdkman's `current` symlink — `sdk use java <version>` retargets it.
# In interactive shells this is then re-prepended by sdkman-init.sh from ~/.zshrc (harmless dedup).
if [[ -d "$HOME/.sdkman/candidates/java/current" ]]; then
  export JAVA_HOME="$HOME/.sdkman/candidates/java/current"
  export PATH="$JAVA_HOME/bin:$PATH"
fi

# Machine-specific settings and work credentials stay out of the public repo
[[ -f ~/.zshenv.local ]] && source ~/.zshenv.local
