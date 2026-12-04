#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
publisher="$root/scripts/publish-gitops-image.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME='Governor test' GIT_AUTHOR_EMAIL='test@example.invalid'
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
remote="$work/remote.git"
alpha="$work/alpha"
beta="$work/beta"
git init -q --initial-branch=main --bare "$remote"
git clone -q "$remote" "$alpha"
mkdir -p "$alpha/manifests"
cat > "$alpha/manifests/deployment.yaml" <<'YAML'
spec:
  template:
    spec:
      containers:
        - name: governor
          image: test-image/governor:prior
        - name: metrics
          image: test-image/metrics:unchanged
YAML
git -C "$alpha" add .
git -C "$alpha" commit -qm 'Initial app source'
git -C "$alpha" push -q origin main
source_sha=$(git -C "$alpha" rev-parse HEAD)
push_candidate() { (cd "$alpha" && bash "$publisher" "$1" test-image); }
remote_main() { git --git-dir="$remote" rev-parse main; }
remote_manifest() { git --git-dir="$remote" show main:manifests/deployment.yaml; }

# Deploy exactly the scanned SHA and preserve the unrelated image.
push_candidate "$source_sha"
published=$(remote_main)
[[ "$published" != "$source_sha" ]]
[[ "$(git --git-dir="$remote" rev-parse main^)" == "$source_sha" ]]
grep -q "image: test-image/governor:$source_sha" <<<"$(remote_manifest)"
grep -q 'image: test-image/metrics:unchanged' <<<"$(remote_manifest)"
push_candidate "$source_sha"
[[ "$(remote_main)" == "$published" ]]

# A run whose source is already superseded cannot roll the manifest back.
git clone -q "$remote" "$beta"
git -C "$beta" commit -q --allow-empty -m 'Newer source'
git -C "$beta" push -q origin main
newer=$(remote_main)
push_candidate "$source_sha"
[[ "$(remote_main)" == "$newer" ]]
grep -q "image: test-image/governor:$source_sha" <<<"$(remote_manifest)"

# Simulate main moving between fetch/check and push under the exact same
# non-fast-forward condition as the real GitOps failure.
git -C "$alpha" fetch -q origin main
git -C "$alpha" switch -q --detach "$newer"
git -C "$beta" commit -q --allow-empty -m 'Concurrent winner'
winner=$(git -C "$beta" rev-parse HEAD)
export GOVERNOR_RACE_REPO="$beta"
cat > "$alpha/.git/hooks/pre-push" <<'HOOK'
#!/usr/bin/env bash
set -euo pipefail
git -C "$GOVERNOR_RACE_REPO" push -q origin main
HOOK
chmod +x "$alpha/.git/hooks/pre-push"
push_candidate "$newer"
[[ "$(remote_main)" == "$winner" ]]
grep -q "image: test-image/governor:$source_sha" <<<"$(remote_manifest)"

# If the remote did not move, do not disguise other push failures as races.
cat > "$alpha/.git/hooks/pre-push" <<'HOOK'
#!/usr/bin/env bash
exit 1
HOOK
if push_candidate "$winner"; then
    echo "Unrelated push failure was not propagated" >&2
    exit 1
fi
[[ "$(remote_main)" == "$winner" ]]
echo "GitOps publication tests passed"
