#!/usr/bin/env bash
# check.sh - every check of this repository in one command. It changes nothing in the repository.
#
#   bash tools/check.sh           all checks (about 4 minutes, mostly the helper tests)
#   bash tools/check.sh --quick   all checks except the slow helper test suite
#
# Needs Git for Windows (bash, git, sha256sum) and Python 3. Checks that need the folders git
# ignores (downloads/, recovery-new/, stick/) are skipped with a note when those are missing.
set -u
cd "$(dirname "$0")/.." || exit 2
QUICK=no
[ "${1:-}" = --quick ] && QUICK=yes
FAILED=0

step() { printf '\n== %s\n' "$1"; }
result() {  # result <exit status> <what was checked>
    if [ "$1" -eq 0 ]; then printf 'ok    %s\n' "$2"; else printf 'FAIL  %s\n' "$2"; FAILED=$((FAILED + 1)); fi
}
skip() { printf 'skip  %s\n' "$1"; }

in_own_repo() {  # true when this folder is the top of its own git repository
    local top
    top=$(git rev-parse --show-toplevel 2>/dev/null) || return 1
    [ "$(cd "$top" && pwd -P)" = "$(pwd -P)" ]
}

tracked_files() {  # NUL-separated names that git tracks or would add, honouring .gitignore
    if in_own_repo; then
        git ls-files -z --cached --others --exclude-standard
        return
    fi
    local tmp status  # before git init: a throwaway repository applies the same .gitignore
    tmp=$(mktemp -d) || return 1
    git init -q "$tmp" && git --git-dir="$tmp/.git" --work-tree=. ls-files -z --others --exclude-standard
    status=$?
    rm -rf "$tmp"
    return "$status"
}

step "Privacy: nothing private in the files git tracks or would add"
set -o pipefail  # git failing upstream must fail the check, not pass as "0 problems"
tracked_files | python -I -B tools/leak_check.py .
result $? "leak check of the files as they are"
set +o pipefail
if in_own_repo && [ -n "$(git ls-files)" ]; then
    sh .githooks/pre-commit
    result $? "leak check of the staged copies (what the next commit would hold)"
else
    skip "leak check of the staged copies (no git index yet)"
fi

step "Stick files: plain ASCII, LF in the scripts macOS runs, valid shell"
bad=0
for f in stick-src/*.sh stick-src/*.txt stick-src/*.cmd stick-src/tools/*.ps1 stick-src/Speed-test/*; do
    if LC_ALL=C grep -q '[^ -~[:space:]]' "$f"; then printf '  not ASCII: %s\n' "$f"; bad=1; fi
done
for f in stick-src/*.sh stick-src/Speed-test/*.pl tools/check.sh tests/test_speedup.sh .githooks/pre-commit; do
    if grep -q $'\r' "$f"; then printf '  CR line ends: %s\n' "$f"; bad=1; fi
done
for f in stick-src/*.sh .githooks/pre-commit; do
    sh -n "$f" || { printf '  sh syntax: %s\n' "$f"; bad=1; }
done
for f in tools/check.sh tests/test_speedup.sh; do
    bash -n "$f" || { printf '  bash syntax: %s\n' "$f"; bad=1; }
done
result "$bad" "stick text files and shell syntax"

step "Python: syntax and unit tests"
python -I -c 'import ast, sys; [ast.parse(open(f, encoding="utf-8").read(), f) for f in sys.argv[1:]]' tools/*.py tests/*.py
result $? "Python syntax"
python -I -B -m unittest discover -s tests
result $? "unit tests (tests/test_tools.py)"

step "Helper speedup.sh with stub macOS commands"
if [ "$QUICK" = yes ]; then
    skip "helper test suite (--quick)"
else
    bash tests/test_speedup.sh . | tail -n 5
    result "${PIPESTATUS[0]}" "helper test suite (tests/test_speedup.sh)"
fi

step "Wi-Fi tool set-wifi.ps1 on a scratch copy"
zip=downloads/zips/itlwm_v2.3.0_stable.kext.zip
if ! command -v powershell.exe >/dev/null 2>&1 || [ ! -f "$zip" ]; then
    skip "set-wifi.ps1 test (needs Windows PowerShell and $zip)"
else
    tmp=$(mktemp -d)
    mkdir -p "$tmp/stick/tools" "$tmp/out"
    cp stick-src/tools/set-wifi.ps1 "$tmp/stick/tools/"
    python -I -c '
import sys, zipfile
from pathlib import Path
archive = zipfile.ZipFile(sys.argv[1])
inner = [n for n in archive.namelist() if n.endswith("itlwm.kext/Contents/Info.plist")][0]
target = Path(sys.argv[2], "EFI/OC/Kexts/itlwm.kext/Contents/Info.plist")
target.parent.mkdir(parents=True)
target.write_bytes(archive.read(inner))' "$zip" "$tmp/stick"
    powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File tests/test_set_wifi.ps1 \
        "$(cygpath -w "$tmp/stick")" "$(cygpath -w "$tmp/out")" | tail -n 1
    result "${PIPESTATUS[0]}" "set-wifi.ps1 end-to-end test (official itlwm Info.plist, made-up networks)"
    rm -rf "$tmp"
fi

step "No-stick start: internal-boot.ps1 on a made-up stick, EFI partition and start menu"
if ! command -v powershell.exe >/dev/null 2>&1; then
    skip "internal-boot.ps1 test (needs Windows PowerShell)"
else
    tmp=$(mktemp -d)
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/test_internal_boot.ps1 \
        "$(cygpath -w stick-src/tools/internal-boot.ps1)" "$(cygpath -w "$tmp")" | tail -n 1
    result "${PIPESTATUS[0]}" "internal-boot.ps1 end-to-end test (made-up bcdedit; the real start menu is never touched)"
    rm -rf "$tmp"
fi

step "Third-party downloads: unchanged since they were checked"
if [ -d downloads ] && [ -d recovery-new ]; then
    sha256sum --quiet -c third-party.sha256
    result $? "SHA-256 of every official download in third-party.sha256"
else
    skip "third-party.sha256 (downloads/ or recovery-new/ missing)"
fi

step "Staged stick: matches its own manifest"
if [ -f stick/MANIFEST.sha256 ]; then
    python -I tools/stage_stick.py verify stick | tail -n 3
    result "${PIPESTATUS[0]}" "stick/ against stick/MANIFEST.sha256"
else
    skip "staged stick (stick/ missing: run tools/stage_stick.py build and tools/build_speedup.py)"
fi

printf '\n'
if [ "$FAILED" -eq 0 ]; then printf 'All checks passed.\n'; else printf '%s check(s) failed.\n' "$FAILED"; fi
[ "$FAILED" -eq 0 ]
