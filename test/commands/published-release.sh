#!/usr/bin/env bash
# Check what a second run of a release finds published, and refuses.
set -uo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/../lib/check.sh"
script=$(cd -- "$bin/../scripts" && pwd)/published-release
mkdir mock-bin registry
# The registry: a file for each image, named after it.
cat > mock-bin/docker <<'DOCKER'
#!/usr/bin/env bash
[ "$1 $2 $3" = 'buildx imagetools inspect' ] || exit 97
[ -z "${UNREACHABLE:-}" ] || { echo 'ERROR: connection refused' >&2; exit 1; }
name=${@: -1}
cat "$REGISTRY/${name##*/}" 2>/dev/null || { echo "ERROR: $name: not found" >&2; exit 1; }
DOCKER
chmod +x mock-bin/docker
export PATH="$work/mock-bin:$PATH" REGISTRY="$work/registry"
commit=1111111111111111111111111111111111111111
other=2222222222222222222222222222222222222222
a=sha256:$(printf 'a%.0s' {1..64})
b=sha256:$(printf 'b%.0s' {1..64})

# publish NAME DIGEST ROLE COMMIT SKILLS [PLATFORM...]
publish() {
    local name=$1 digest=$2 role=$3 from=$4 skills=$5 platform images=
    shift 5
    [ $# -gt 0 ] || set -- linux/amd64 linux/arm64
    for platform in "$@"; do
        images="$images${images:+,}\"$platform\":{\"config\":{\"Labels\":{\"org.clankos.role\":\"$role\",\"org.clankos.release\":\"v1.2.3\",\"org.opencontainers.image.revision\":\"$from\",\"org.clankos.skills\":\"$skills\"}}}"
    done
    echo "{\"manifest\":{\"digest\":\"$digest\"},\"image\":{$images}}" > "registry/$name:v1.2.3"
}
finds() { [ "$("$script" example/clankos v1.2.3 $commit)" = "$(printf 'skills=%s\nruntime=%s' "$1" "$2")" ]; }
refuses() { status 1 "$script" example/clankos v1.2.3 $commit; }

check 'a first run finds nothing' finds '' ''
publish clankos-skills $a skills $commit ''
check 'a run that stopped after the skills image is resumed' finds $a ''
publish clankos $b runtime $commit $a
check 'a whole release is found' finds $a $b
publish clankos $b runtime $commit $b
check 'a runtime that records other skills is refused' refuses
publish clankos $b runtime $other $a
check 'a runtime of another commit is refused' refuses
rm registry/clankos:v1.2.3
publish clankos-skills $a skills $other ''
check 'a skills image of another commit is refused' refuses
publish clankos-skills $a runtime $commit ''
check 'an image of the other role is refused' refuses
publish clankos-skills $a skills $commit '' linux/amd64
check 'an image that lacks a platform is refused' refuses
rm registry/clankos-skills:v1.2.3
publish clankos $b runtime $commit $a
check 'a runtime without its skills image is refused' refuses
rm registry/clankos:v1.2.3
check 'a registry that does not answer is no empty registry' env UNREACHABLE=1 bash -c '! "$@"' _ "$script" example/clankos v1.2.3 $commit
check 'a release is named vX.Y.Z' status 2 "$script" example/clankos latest $commit
[ "$failures" -eq 0 ]
