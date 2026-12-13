#!/usr/bin/env bash
# Render the fixtures and check the `enabled` switch of the external shortcode.
# Run from any directory: bash tests/run.sh
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
quarto render . --quiet

failures=0
check() {
  local file=$1 expected=$2 count
  count=$(grep -c 'Included marker paragraph' "_site/${file}.html" || true)
  if [ "${count}" != "${expected}" ]; then
    echo "FAIL ${file}: expected ${expected} marker(s), found ${count}" >&2
    failures=$((failures + 1))
  else
    echo "ok   ${file}"
  fi
}

check enabled-block 1
check enabled-inline 1
check disabled-block 0
check disabled-inline 0
check q2-include 3

# A disabled call leaves no placeholder and no empty paragraph.
for file in disabled-block disabled-inline; do
  if grep -q '?external' "_site/${file}.html"; then
    echo "FAIL ${file}: shortcode placeholder left behind" >&2
    failures=$((failures + 1))
  fi
  if grep -q '<p></p>' "_site/${file}.html"; then
    echo "FAIL ${file}: empty paragraph left behind" >&2
    failures=$((failures + 1))
  fi
done

# Each failed call leaves no placeholder and no empty paragraph, and the text around it stays.
if grep -q '?external' "_site/error-paths.html"; then
  echo "FAIL error-paths: shortcode placeholder left behind" >&2
  failures=$((failures + 1))
fi
if grep -q '<p></p>' "_site/error-paths.html"; then
  echo "FAIL error-paths: empty paragraph left behind" >&2
  failures=$((failures + 1))
fi
for marker in 'Start marker' 'Second marker' 'Third marker' 'Fourth marker' 'End marker'; do
  if ! grep -q "${marker}" "_site/error-paths.html"; then
    echo "FAIL error-paths: '${marker}' missing" >&2
    failures=$((failures + 1))
  fi
done

exit "${failures}"
