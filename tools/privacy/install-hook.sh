#!/bin/sh
# Installs the pre-push hook for this clone and all of its worktrees.
set -eu

if git config core.hooksPath >/dev/null; then
  echo "core.hooksPath is set, so git would ignore this hook. Unset it first." >&2
  exit 1
fi

hook=$(git rev-parse --path-format=absolute --git-common-dir)/hooks/pre-push
if [ -e "$hook" ] && ! grep -q "tools/privacy/check.mjs" "$hook"; then
  echo "There is already another pre-push hook. Move it away first." >&2
  exit 1
fi

mkdir -p "$(dirname "$hook")"
# The hook refuses if a branch lacks the check, rather than letting the push through.
cat >"$hook" <<'EOF'
#!/bin/sh
check=$(git rev-parse --show-toplevel)/tools/privacy/check.mjs
if [ ! -f "$check" ]; then
  echo "Push refused: this branch has no tools/privacy/check.mjs. Merge main first." >&2
  exit 1
fi
exec node "$check" pre-push "$@"
EOF
chmod +x "$hook"
echo "Installed the pre-push hook."
