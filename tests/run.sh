#!/usr/bin/env bash
# Render the fixtures and check the external shortcode.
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

# Each failed call gives a warning, and the render goes on.
log=$(quarto render error-paths.qmd 2>&1)
for message in 'Line range ' 'Section or div '; do
  if ! grep -qF "(W) [external] ${message}" <<<"${log}"; then
    echo "FAIL error-paths: no warning '${message}'" >&2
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

# A remote file shows its shortcodes as text, unless the document asks to run them.
# The files are served from this machine, so the test needs no network.
work=remote/_work
rm -rf "${work}"
mkdir -p "${work}"
server=''
q2_dir=''
missing_dir=''
trap 'if [ -n "${server}" ]; then kill "${server}"; fi; rm -rf "${work}" ${q2_dir:+"${q2_dir}"} ${missing_dir:+"${missing_dir}"} {remote,md}-*.qmd {remote,md}-*.html {remote,md}-*_files' EXIT
python3 remote/serve.py remote "${work}/port" &
server=$!
tries=0
while [ ! -s "${work}/port" ]; do
  tries=$((tries + 1))
  sleep 0.1
  if [ "${tries}" -gt 100 ] || ! kill -0 "${server}" 2>/dev/null; then
    echo 'FAIL remote: the local server did not start' >&2
    exit 1
  fi
done
address="127.0.0.1:$(cat "${work}/port")"

# A local file with a colon in its name is not a remote file. The name is not
# valid on Windows, so the test writes the file instead of the repository.
cp remote/source.qmd "${work}/local:colon.qmd"

page() {
  local name=$1 option=$2
  shift 2
  {
    printf -- '---\ntitle: "%s"\n' "${name}"
    if [ -n "${option}" ]; then
      printf 'extensions:\n  external:\n    remote-shortcodes: %s\n' "${option}"
    fi
    printf -- '---\n'
    printf '\n{{< external %s >}}\n' "$@"
  } >"${name}.qmd"
  if ! EXTERNAL_TEST_VALUE=value-of-the-build quarto render "${name}.qmd" --quiet; then
    echo "render failed: ${name}" >&2
    return 1
  fi
}

# The number of lines of a page that hold the value of the variable.
shown() {
  grep -c 'value-of-the-build' "$1.html" || true
}

expect() {
  local name=$1 what=$2
  shift 2
  if "$@"; then
    echo "ok   ${name}: ${what}"
  else
    echo "FAIL ${name}: ${what}" >&2
    failures=$((failures + 1))
  fi
}

page remote-qmd '' "http://${address}/source.qmd"
page remote-md '' "http://${address}/source.md"
page remote-part '' "http://${address}/source.qmd#part"
page remote-lines '' "http://${address}/source.qmd#L1-3"
page remote-case '' "HTTP://${address}/source.qmd"
page remote-relative '' "//${address}/source.qmd"
page remote-string '"yes"' "http://${address}/source.qmd"
page remote-on 'true' "http://${address}/source.qmd"
page remote-local '' "${work}/local:colon.qmd"
# A Markdown file never runs its shortcodes, wherever it comes from.
cp remote/source.md "${work}/source.markdown"
page md-local '' remote/source.md
page md-markdown '' "${work}/source.markdown"
page md-part '' 'remote/source.md#part'
page md-lines '' 'remote/source.md#L1-13'
page md-remote-on 'true' "http://${address}/source.md"

for name in md-local md-markdown md-part md-lines md-remote-on; do
  expect "${name}" 'no shortcode runs' [ "$(shown "${name}")" = 0 ]
  # A copy of a code block gives the text as the author wrote it.
  expect "${name}" 'no invisible character in code' \
    [ "$(sed -n '/<pre/,/<\/pre>/p;s/.*\(<code[^>]*>[^<]*<\/code>\).*/\1/p' "${name}.html" | grep -c $'\u2060')" = 0 ]
done
for name in md-local md-markdown md-remote-on; do
  for text in \
    'Text {{&lt; env EXTERNAL_TEST_VALUE &gt;}} and {{&lt;env EXTERNAL_TEST_VALUE&gt;}}' \
    '>{{&lt;env EXTERNAL_TEST_VALUE&gt;}}</code>' \
    '{{&lt; env EXTERNAL_TEST_VALUE "{x}" &gt;}}' \
    '{{&lt; meta {{&lt; env EXTERNAL_TEST_VALUE &gt;}} &gt;}}'; do
    expect "${name}" "shows ${text}" grep -qF "${text}" "${name}.html"
  done
done

for name in remote-qmd remote-md remote-part remote-lines remote-case remote-relative remote-string; do
  expect "${name}" 'no shortcode runs' [ "$(shown "${name}")" = 0 ]
done
for name in remote-qmd remote-md remote-case remote-relative remote-string; do
  for text in \
    'Text {{&lt; env EXTERNAL_TEST_VALUE &gt;}} and {{&lt;env EXTERNAL_TEST_VALUE&gt;}}' \
    '>{{&lt;env EXTERNAL_TEST_VALUE&gt;}}</code>' \
    '{{&lt; env EXTERNAL_TEST_VALUE "{x}" &gt;}}' \
    '{{&lt; external included.md &gt;}}' \
    'href="https://example.org/%7B%7B%3C'; do
    expect "${name}" "shows ${text}" grep -qF "${text}" "${name}.html"
  done
done
expect remote-qmd 'shows an escaped shortcode as Quarto does' grep -qF 'and {{&lt; env ESCAPED &gt;}} and' remote-qmd.html
expect remote-on 'runs the shortcodes' [ "$(shown remote-on)" -gt 0 ]
expect remote-local 'runs the shortcodes' [ "$(shown remote-local)" -gt 0 ]

# Quarto 2 cannot parse a shortcode in an included file, so the extension shows
# each one as text, in a local file and in a remote file.
if command -v q2 >/dev/null; then
  q2_dir=$(mktemp -d)
  cp -R ../_extensions "${q2_dir}/_extensions"
  cp remote/source.md remote/source.qmd included.md "${q2_dir}/"
  for source in source.md source.qmd "http://${address}/source.md" "http://${address}/source.qmd"; do
    name="q2 ${source/"${address}"/remote}"
    printf -- '---\ntitle: "value-of-the-title"\n---\n\n{{< external %s >}}\n' "${source}" >"${q2_dir}/page.qmd"
    rm -f "${q2_dir}/page.html"
    if ! (cd "${q2_dir}" && EXTERNAL_TEST_VALUE=value-of-the-build q2 render page.qmd --quiet); then
      expect "${name}" 'renders' false
      continue
    fi
    # The title of the page is left out, and Quarto 2 writes `"` in code as an entity.
    body=$(sed -n '/<main/,/<\/main>/p' "${q2_dir}/page.html" | sed -e '/<header/,/<\/header>/d' -e 's/&quot;/"/g')
    expect "${name}" 'no shortcode runs' \
      [ "$(grep -cE 'value-of-the-(build|title)|quarto-unresolved-shortcode|qqshortcode' <<<"${body}")" = 0 ]
    for text in \
      'Text {{&lt; env EXTERNAL_TEST_VALUE &gt;}} and {{&lt;env EXTERNAL_TEST_VALUE&gt;}} and {{&lt; env ESCAPED &gt;}} and {{% env PERCENT %}}.' \
      'Title {{&lt; meta title &gt;}}, {{&lt;meta title&gt;}}, {{&lt; meta title &gt;}} and {{% meta title %}}.' \
      '>{{&lt;env EXTERNAL_TEST_VALUE&gt;}}</code>' \
      '{{&lt; env EXTERNAL_TEST_VALUE "{x}" &gt;}}' \
      '{{&lt; external included.md &gt;}}' \
      'href="https://example.org/{{%3C' \
      'id="about-meta-title"'; do
      expect "${name}" "shows ${text}" grep -qF "${text}" <<<"${body}"
    done
  done
else
  echo 'skip q2: q2 is not on the path'
fi

# A file or URL that cannot be read gives one warning for each call, with the
# same words on both engines, and the rest of the page stays.
missing_dir=$(mktemp -d)
cp -R ../_extensions "${missing_dir}/_extensions"
cp included.md "${missing_dir}/"
cat >"${missing_dir}/page.qmd" <<PAGE
---
title: "Missing"
format: html
---

Start marker.

{{< external nope.md >}}

Inline {{< external nope.md#part >}} marker.

{{< external http://${address}/nope.md >}}

{{< external https://absent.invalid/nope.md >}}

{{< external included.md >}}

End marker.
PAGE
for engine in quarto q2; do
  if ! command -v "${engine}" >/dev/null; then
    continue
  fi
  name="${engine} missing"
  rm -f "${missing_dir}/page.html"
  if ! log=$(cd "${missing_dir}" && "${engine}" render page.qmd 2>&1); then
    expect "${name}" 'renders' false
    continue
  fi
  for target in 'nope.md 2' "http://${address}/nope.md 1" 'https://absent.invalid/nope.md 1'; do
    message="[external] Could not open file '${target% *}'. Please check that the file path is correct and the file is accessible."
    expect "${name}" "${target##* } warning(s) for ${target% *}" \
      [ "$(grep -E '^(\(W\)|Warning:) ' <<<"${log}" | grep -cF "${message}")" = "${target##* }" ]
  done
  for text in 'Start marker' '<p>Inline *marker\.</p>' 'Included marker paragraph' 'End marker'; do
    expect "${name}" "keeps ${text}" grep -q "${text}" "${missing_dir}/page.html"
  done
  expect "${name}" 'leaves no placeholder and no empty paragraph' \
    [ "$(grep -cE '\?external|<p></p>' "${missing_dir}/page.html")" = 0 ]
done

exit "${failures}"
