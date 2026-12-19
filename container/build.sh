#!/usr/bin/env bash
# container/build.sh [OUT.sif]
#
# Builds the kit's Apptainer image and its .sha256 from this checkout: every file git
# tracks or would track, as it is in the working tree. The build runs the unit tests. The
# self-test then runs in the finished image, and only an image that passes it becomes
# OUT.sif. OUT.sif must not exist yet.
#
# Needs apptainer, internet access and about 10 GB of free disk; takes about 3 minutes.
# Without apptainer:
#   pixi exec --spec apptainer=1.5.4 container/build.sh
# If the build stops on newuidmap or on libfakeroot.so, set APPTAINER_IGNORE_SUBUID=1 and
# APPTAINER_IGNORE_FAKEROOT_COMMAND=1.
# setup downloads EPIMIGHT and pedigreegraph through the GitHub API, which allows 60
# anonymous requests an hour per address. Set GITHUB_PAT to a token to use it instead;
# the build's %post gets it as APPTAINERENV_GITHUB_PAT, which the image does not keep.
set -euo pipefail
if [ -n "${GITHUB_PAT:-}" ]; then export APPTAINERENV_GITHUB_PAT=$GITHUB_PAT; fi

repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
commit=$(git -C "$repo" rev-parse HEAD)
version=$(git -C "$repo" describe --tags --always)
# Untracked files go into the image too, and `git describe --dirty` doesn't count them.
[ -z "$(git -C "$repo" status --porcelain)" ] || version+=-dirty
out=$(realpath -m -- "${1:-nordic-geno-epimight-$version.sif}")
if [ -e "$out" ]; then
    echo "$out already exists; move it away or name another OUT.sif" >&2
    exit 1
fi
# The image is built and tested as $part, and renamed to OUT.sif once it passes.
part=$out.part

work=$(mktemp -d "${APPTAINER_TMPDIR:-${TMPDIR:-/tmp}}/kit-image.XXXXXX")
trap 'rm -rf "$work" "$part"' EXIT
# The image's files take their modes from here, and other users must be able to read them.
umask 022
mkdir "$work/src"
cd "$repo"
git ls-files -z --cached --others --exclude-standard |
    while IFS= read -r -d '' file; do
        # A tracked file deleted from the working tree is still listed.
        if [ -e "$file" ] || [ -L "$file" ]; then printf '%s\0' "$file"; fi
    done |
    tar --null --files-from=- -cf - | tar -C "$work/src" -xf -

cd "$work"
# --force lets %labels replace the base image's labels; it would also replace an existing
# file, which is why the build writes $part and not OUT.sif.
apptainer build --force --notest --build-arg "KIT_COMMIT=$commit" \
    --build-arg "KIT_VERSION=$version" --build-arg "KIT_CREATED=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    "$part" src/container/nordicepimight.def
if ! apptainer test "$part"; then
    echo "the self-test failed in the built image; $out was not written" >&2
    exit 1
fi
mv -- "$part" "$out"
cd "$(dirname "$out")"
sha256sum "$(basename "$out")" | tee "$out.sha256"
