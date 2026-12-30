#!/usr/bin/env bash
# Install from an external bundle, retain owned slots, then run a fresh
# clone: its committed bundle runs, it clones the responsibility the
# garden mounts from a remote, and the responsibility's own committed
# bundle runs there.
set -uo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/../lib/check.sh"
image_remote
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
mkdir -p 'bundle store' garden/.clankos garden/bin child/.clanka
cp -R "$repo/skills/clankos-lint" 'bundle store/lint'
bundle="$work/bundle store/lint/scripts/clankos"
# A responsibility, a repository of its own, with method zero's lint
# installed and committed.
cd child || exit 1
git init -qb master
{ printf 'pos: 2\nprojects: projects/\nmethodologies:\n'; method_zero clankos-lint; } > .clanka/config.yml
printf ':PROPERTIES:\n:ID: child-intray\n:END:\n#+TITLE: Intray\n\n* Unsorted\n' > intray.org
git add . && git commit -qm 'Create a responsibility'
"$bundle" clankos-run install > "$work/out" 2> "$work/err"
check 'the responsibility installs from the bundle' test $? -eq 0
git add -A && git commit -qm 'Install bundles'
cd ../garden || exit 1
git init -qb master
# The garden fills the slots itself, declares only clankos-lint of
# method zero, and mounts the responsibility from its remote.
{ printf 'pos: 2\nprojects: projects/\nbin: bin\nchildren:\n  - path: child\n    remote: %s\nmethodologies:\n' "$work/child"
  method_zero clankos-lint; } > .clankos/config.yml
printf ':PROPERTIES:\n:ID: intray\n:END:\n#+TITLE: Intray\n\n* Unsorted\n' > intray.org
for slot in capture start-up wrap-up; do
    mkdir -p ".agents/skills/$slot"
    printf '#!/bin/sh\nprintf "Owned slot.\\n"\n' > "bin/$slot"
    chmod +x "bin/$slot"
    printf '%s\n' '---' "name: $slot" 'description: Owned fixture slot.' '---' > ".agents/skills/$slot/SKILL.md"
done
git add . && git commit -qm 'Create owned slots'
"$bundle" clankos-run install > "$work/out" 2> "$work/err"
install_status=$?
check 'external bundle installs through both images' test "$install_status" -eq 0
if [ "$install_status" -ne 0 ]; then cat "$work/out"; fi
cat "$work/err"
for slot in capture start-up wrap-up; do
    check "$slot command remains owned" git diff --quiet -- "bin/$slot"
    check "$slot skill remains owned" git diff --quiet -- ".agents/skills/$slot/SKILL.md"
done
for resource in clankos clankos-install capture start-up wrap-up; do
    check "installed $resource matches release source" cmp -s ".agents/skills/clankos-lint/scripts/$resource" "$repo/skills/clankos-lint/scripts/$resource"
done
git add . && git commit -qm 'Install bundles'
git clone -q . ../clone
cd ../clone || exit 1
check 'fresh clone has no ignored wrappers' test ! -e .clankos/auto/bin
.agents/skills/clankos-lint/scripts/clankos capture -- 'Fresh clone task' > "$work/out" 2> "$work/err"
check 'installed bundle runs from fresh clone' test $? -eq 0
cat "$work/err"
check 'explicit bundle bypasses owned slot command' grep -q 'Fresh clone task' intray.org
check 'capture leaves wrappers absent in a fresh clone' test ! -e .clankos/auto
# The bundle's commands run in the container, and the clone of a
# declared repository is made on the host, by bin/responsibility-tree,
# which a fresh clone has once initiate.sh has made its bin/.
"$bin/responsibility-tree" > "$work/out" 2> "$work/err"
check 'the fresh clone clones the responsibility from its remote' \
    test "$(git -C child config --get remote.origin.url)" = "$work/child"
(cd child && .agents/skills/clankos-lint/scripts/clankos capture -- 'Responsibility task' > "$work/out" 2> "$work/err")
check "the responsibility's committed bundle runs in the cloned responsibility" \
    grep -q 'Responsibility task' child/intray.org
check 'and works on the responsibility alone' sh -c "! grep -q 'Responsibility task' intray.org"
check 'the garden does not see the cloned responsibility' \
    test -z "$(git status --porcelain --untracked-files=all -- child)"
mkdir -p "$work/mock-bin" "$work/calls"
cp "$repo/test/lib/fake-docker" "$work/mock-bin/docker"
chmod +x "$work/mock-bin/docker"
export PATH="$work/mock-bin:$PATH" DOCKER_ARGS="$work/args" DOCKER_STDIN="$work/stdin" DOCKER_LOG="$work/calls"
cd "$work" || exit 1
python3 - <<'SOCKET'
import socket
with socket.socket(socket.AF_UNIX) as agent:
    agent.bind('agent.sock')
SOCKET
cd "$work/clone" || exit 1
export CLANKOS_IMAGE=example/clankos:root CLANKOS_SKILLS_IMAGE= GH_TOKEN=fixture-token SSH_AUTH_SOCK="$work/agent.sock"
"$bundle" install > "$work/out" 2> "$work/err"
check 'no container receives credentials that were not asked for' sh -c '! grep -qE "GH_TOKEN|SSH_AUTH_SOCK" "$DOCKER_LOG"/[0-9]*'
"$bundle" clankos-run --github-token --ssh-agent install > "$work/out" 2> "$work/err"
check 'nested dispatcher completes installer orchestration' test $? -eq 0
check 'only Node receives installer credentials' python3 - "$DOCKER_LOG" <<'CHECK'
import pathlib, sys
root = pathlib.Path(sys.argv[1]); count = int((root / 'count').read_text())
calls = [(root / str(i)).read_bytes().split(b'\0')[:-1] for i in range(count - 2, count + 1)]
for call in (calls[0], calls[2]):
    assert b'GH_TOKEN' not in call
    assert not any(b'SSH_AUTH_SOCK' in arg for arg in call)
assert b'GH_TOKEN' in calls[1]
assert b'SSH_AUTH_SOCK=/tmp/ssh-agent.sock' in calls[1]
assert b'example/clankos-skills:root' in calls[1]
CHECK
# The fake docker gives no digest for the label that would record one.
check 'install refuses a digest that records no skills image' \
    status 1 env CLANKOS_IMAGE="example/clankos:root@sha256:$(printf 'a%.0s' {1..64})" "$bundle" install
[ "$failures" -eq 0 ]
