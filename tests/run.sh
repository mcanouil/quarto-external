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

# Sections of one file, included more than once. Each call gets its own blocks,
# and the file is parsed again only when a call repeats a figure, theorem or callout.
if diff <(
  grep -oE '<h[1-6][^>]*>(One|Two|Three|Usage)<|(Figure&nbsp;|Theorem )[0-9]+|<code> *[a-z]+-code|Parses: [0-9]+' \
    _site/section-cache.html | sed -E 's/<(h[1-6])[^>]*>/\1 /; s/<$//; s/&nbsp;/ /'
) - <<'EXPECTED'
h2 One
<code>one-code
Figure 1
Theorem 1
h1 Two
<code>two-code
h1 Three
h2 Usage
<code>    usage-code
h3 One
<code>one-code
Figure 2
Theorem 2
h3 Usage
<code>usage-code
h2 Usage
<code>    usage-code
h1 One
<code>one-code
Figure 3
Theorem 3
h1 Two
<code>    two-code
h1 Three
h2 Usage
<code>    usage-code
h1 Two
<code>    two-code
h1 Two
Parses: 5
EXPECTED
then
  echo "ok   section-cache"
else
  echo "FAIL section-cache: output differs, see above" >&2
  failures=$((failures + 1))
fi

exit "${failures}"
