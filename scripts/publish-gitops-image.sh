#!/usr/bin/env bash
# Publish a scanned image to the current main manifest without rebasing stale work.
set -euo pipefail

source_sha=$1
registry_namespace=$2
[[ "$source_sha" =~ ^[0-9a-f]{40}$ ]] || { echo "Invalid source commit" >&2; exit 2; }
[[ "$registry_namespace" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || { echo "Invalid registry namespace" >&2; exit 2; }
cd "$(git rev-parse --show-toplevel)"
[[ -z "$(git status --porcelain)" ]] || { echo "GitOps publisher needs a clean checkout" >&2; exit 1; }

refresh_main() {
    git fetch --no-tags origin '+refs/heads/main:refs/remotes/origin/main' >&2 &&
        git rev-parse --verify refs/remotes/origin/main
}

remote_tip=$(refresh_main)
if [[ "$remote_tip" != "$source_sha" ]]; then
    echo "Superseded: main is $remote_tip; not deploying $source_sha"
    exit 0
fi

git switch --detach "$source_sha"
manifest=manifests/deployment.yaml
pattern='^[[:space:]]+image:[[:space:]]+[^[:space:]]+/governor:[^[:space:]]+[[:space:]]*$'
image_count=$(awk -v image_pattern="$pattern" '$0 ~ image_pattern {count++} END {print count+0}' "$manifest")
[[ "$image_count" == 1 ]] || { echo "Expected exactly one Governor image in $manifest; found $image_count" >&2; exit 1; }
new_image="$registry_namespace/governor:$source_sha"
sed -E "s|^([[:space:]]+image:[[:space:]]+)[^[:space:]]+/governor:[^[:space:]]+[[:space:]]*$|\\1$new_image|" "$manifest" > "$manifest.tmp"
mv "$manifest.tmp" "$manifest"
grep -Eq "$pattern" "$manifest"
if git diff --quiet -- "$manifest"; then
    echo "Already current: $new_image"
    exit 0
fi

git add -- "$manifest"
git -c user.name='GitHub Actions Bot' -c user.email='actions@github.com' commit -m "Deploy: Update Governor image to $source_sha"

# Only a regular fast-forward push is allowed. If someone moved main while this
# job prepared its commit, never rebase the old manifest onto their newer work.
if git push origin HEAD:refs/heads/main; then
    echo "Published $new_image"
    exit 0
fi
remote_tip=$(refresh_main)
if [[ "$remote_tip" != "$source_sha" ]]; then
    echo "Superseded during publication: main is $remote_tip; not overwriting it"
    exit 0
fi
echo "Failed to publish $new_image although main is unchanged" >&2
exit 1
