--- @module "external"
--- @license MIT
--- @copyright 2026 Mickaël Canouil
--- @author Mickaël Canouil

--- Extension name constant
local EXTENSION_NAME = 'external'

--- Maximum sensible absolute value for heading shift.
--- Headings span levels 1-6, so a shift outside [-5, 5] always saturates.
local MAX_SHIFT_MAGNITUDE = 5

--- Load modules
local log = require(quarto.utils.resolve_path('_vendor/quarto-lua-modules/logging.lua'):gsub('%.lua$', ''))
local validation = require(quarto.utils.resolve_path('_modules/validation.lua'):gsub('%.lua$', ''))
local content = require(quarto.utils.resolve_path('_vendor/quarto-lua-modules/content-extraction.lua'):gsub('%.lua$', ''))
local header_utils = require(quarto.utils.resolve_path('_modules/header-utils.lua'):gsub('%.lua$', ''))
local schema = require(quarto.utils.resolve_path('_vendor/quarto-wizard/schema.lua'):gsub('%.lua$', ''))
local check = require(quarto.utils.resolve_path('_vendor/quarto-lua-modules/schema-check.lua'):gsub('%.lua$', ''))
local engine = require(quarto.utils.resolve_path('_vendor/quarto-lua-modules/engine.lua'):gsub('%.lua$', ''))

--- The schema check, built once and reused by every shortcode call. It reads
--- `_schema.yml` on the way in and checks each call against the entry that
--- describes it.
---
--- `check.shortcode` checks the document options (the `enabled` switch) once
--- per render, before the first call.
---
--- The validator is injected rather than required by the check module, so the
--- two vendored sources stay independent of where the other was placed.
---
--- The extension contributes a shortcode and no filter, so the check runs from
--- the shortcode handler. There is nowhere else it could run.
---
--- A schema that cannot be read is reported by the module as an error and the
--- render carries on: a configuration file must not stop a document.
local checker = check.new(schema, EXTENSION_NAME)

--- In-memory cache of fetched file contents, keyed by URI.
--- Avoids refetching the same file for repeated shortcodes in one render.
--- Lifetime is one Lua state, which Quarto re-creates per render, so this
--- never leaks across documents in batch renders.
--- @type table<string, string>
local fetch_cache = {}

--- Fetch file contents, using the in-process cache when possible.
--- @param uri string File URI to fetch
--- @return string|nil Contents, or nil on fetch failure
local function fetch_contents(uri)
  if fetch_cache[uri] ~= nil then
    return fetch_cache[uri]
  end
  local _mt, fetched = pandoc.mediabag.fetch(uri)
  if not fetched then
    return nil
  end
  fetch_cache[uri] = fetched
  return fetched
end

--- Strip YAML frontmatter from markdown source.
--- Handles both standard `---\n...\n---\n` blocks and the edge case where
--- the closing `---` has no trailing newline (the file ends at the fence).
--- @param contents string Raw file contents
--- @return string Contents without YAML frontmatter
local function strip_yaml_frontmatter(contents)
  if contents == nil or contents == '' then
    return contents or ''
  end
  if not contents:match('^%s*%-%-%-') then
    return contents
  end
  local _, yaml_end = contents:find('\n%-%-%-%s*\n', 1, false)
  if not yaml_end then
    -- Closing fence at end of string with no trailing newline.
    _, yaml_end = contents:find('\n%-%-%-%s*$', 1, false)
  end
  if yaml_end then
    return contents:sub(yaml_end + 1)
  end
  return contents
end

--- Escape every Quarto shortcode in the source so it renders verbatim.
--- Iterates from innermost to outermost using opaque placeholders so a
--- shortcode body containing another shortcode is handled correctly.
--- Each `{{< ... >}}` becomes `{{{< ... >}}}` (Quarto's literal form).
--- @param source string Source markdown
--- @return string Source with all shortcodes escaped
local function escape_shortcodes(source)
  if source == nil or source == '' then
    return source or ''
  end
  --- @type table<integer, string> Stored escaped tokens.
  local store = {}
  --- @type integer Placeholder index counter.
  local idx = 0
  --- @type string|nil Previous iteration value, for fixed-point detection.
  local prev
  --- @type integer Safety counter to avoid pathological inputs.
  local iter = 0
  -- The pattern excludes `{` and `}` in the body, so each pass only matches
  -- shortcodes that contain no nested shortcodes. Replacing matches with
  -- placeholders that contain no braces exposes the next-outer layer on the
  -- following pass, working outward to a fixed point.
  repeat
    iter = iter + 1
    if iter > 100 then
      break
    end
    prev = source
    source = source:gsub('{{<([^{}]-)[ \t]>}}', function(body)
      idx = idx + 1
      store[idx] = '{{{<' .. body .. ' >}}}'
      return '\x01' .. idx .. '\x02'
    end)
  until source == prev
  -- Placeholders use control characters that never appear in the escaped form,
  -- so a single pass restores every one.
  source = source:gsub('\x01(%d+)\x02', function(n)
    return store[tonumber(n)]
  end)
  return source
end

--- Word joiners (U+2060) are invisible. The first stops `{{<` from opening a shortcode,
--- and the second stops `<name` from being read as an HTML tag.
local OPENER = '{{<'
local BROKEN_OPENER = '{{\u{2060}<\u{2060}'

--- Tell whether a URI is read from the network or carries its own content.
--- This follows Pandoc, which reads a `file:` URI and a path without a scheme
--- from disk. A scheme has two letters or more, so a drive letter is not one.
--- @param uri string File URI without its fragment
--- @return boolean
local function is_remote(uri)
  if uri:match('^//') then
    return true
  end
  local scheme = uri:match('^(%a[%w+.%-]+):')
  return scheme ~= nil and scheme:lower() ~= 'file'
end

--- The answer of `runs_included_shortcodes`, asked once.
--- @type boolean|nil
local quarto1

--- Tell whether this Quarto runs the shortcodes of parsed content.
--- Quarto 2 does not.
--- @return boolean
local function runs_included_shortcodes()
  if quarto1 == nil then
    local _, reason = engine.string_to_blocks('')
    quarto1 = reason == nil
  end
  return quarto1
end

--- Reduce a shortcode that the author escaped to the text that Quarto shows for it.
--- @param source string Source markdown
--- @return string
local function unescape_shortcodes(source)
  return (source
    :gsub('{{{<(.-)>}}}', '{{<%1>}}')
    :gsub('{{</%*(.-)%*/>}}', '{{<%1>}}'))
end

--- Break every shortcode opener in the source, before any parser reads it.
--- @param source string Source markdown
--- @return string
local function break_shortcodes(source)
  return (unescape_shortcodes(source):gsub(OPENER, BROKEN_OPENER))
end

--- Replace every shortcode with a token before Quarto 2 reads the source.
--- Its parser makes its own shortcode node of `{{< name >}}`, and stops the
--- render on the forms it cannot read, such as `{{<name>}}` and `{{% name %}}`.
--- @param source string Source markdown
--- @return string source The source with one token for each shortcode
--- @return function reveal Puts the shortcodes back in parsed blocks, with broken openers
local function hide_shortcodes(source)
  local store, parts, position = {}, {}, 1
  source = unescape_shortcodes(source)
  while true do
    local start = source:find('{{+[<%%&]', position)
    if not start then
      break
    end
    -- The braces of a shortcode balance, unless a quoted value holds one. A
    -- shortcode that has no closer in its paragraph keeps only its opener hidden.
    local span = source:match('^%b{}', start)
    if not (span and span:match('[>%%;]}}+$')) then
      span = source:match('^{{+[<%%&].-[>%%;]}}+', start)
      if not span or span:find('\n%s*\n') then
        span = source:match('^{{+[<%%&]', start)
      end
    end
    store[#store + 1] = span:gsub(OPENER, BROKEN_OPENER)
    parts[#parts + 1] = source:sub(position, start - 1)
    -- A plain word, because the parser rejects control and private-use characters.
    parts[#parts + 1] = 'qqshortcode' .. #store .. 'qq'
    position = start + #span
  end
  parts[#parts + 1] = source:sub(position)

  -- The JSON of the blocks holds every text field, also in the nodes that a
  -- walk does not reach, such as the footnote definitions of Quarto 2.
  local function reveal(blocks)
    -- An identifier made from the heading text holds the token. Without it,
    -- Quarto makes the identifier again from the text that shows.
    local plain = pandoc.Div(blocks):walk({
      Header = function(el)
        if el.identifier:find('qqshortcode', 1, true) then
          el.identifier = ''
        end
        return el
      end
    }).content
    local json = pandoc.write(pandoc.Pandoc(plain), 'json'):gsub('qqshortcode(%d+)qq', function(n)
      local text = store[tonumber(n)]
      return text and quarto.json.encode(text):sub(2, -2)
    end)
    return pandoc.read(json, 'json').blocks
  end

  return table.concat(parts), reveal
end

--- Show broken openers as written again, in every place where that cannot run
--- them, and break the openers that the parser decoded (`&lt;` in an attribute).
--- Quarto runs shortcodes in code, raw content, math, link targets and
--- attributes, so plain text is the only place that needs no other form.
--- @param blocks table Parsed blocks
--- @return pandoc.Blocks
local function disarm_blocks(blocks)
  local function restore(text)
    return (text:gsub(BROKEN_OPENER, OPENER))
  end
  local function broken(text)
    return (restore(text):gsub(OPENER, BROKEN_OPENER))
  end

  local function attributes(el)
    for name, value in pairs(el.attributes) do
      if value:find(OPENER, 1, true) then
        el.attributes[name] = broken(value)
      end
    end
    return el
  end

  local function code(el)
    local text = restore(el.text)
    if text:find(OPENER, 1, true) then
      el.text = text
      el.attributes.shortcodes = 'false'
    end
    return el
  end

  local function raw(el)
    local text = restore(el.text)
    if text:find(OPENER, 1, true) then
      el.text = el.format:match('^html') and (text:gsub(OPENER, '{{&lt;')) or broken(text)
    end
    return el
  end

  -- A shortcode node can be written by hand, without `{{<`, so it is removed.
  local function container(el)
    if el.attributes.__quarto_custom_type == 'Shortcode' then
      return {}
    end
    return attributes(el)
  end

  -- A URL holds no invisible character, so its `<` is percent-encoded instead.
  local function url(target)
    local bare = target:gsub('%%E2%%81%%A0', ''):gsub('\u{2060}', '')
    return (bare:gsub(OPENER, '{{%%3C'))
  end

  return pandoc.Div(blocks):walk({
    Str = function(el)
      el.text = restore(el.text)
      return el
    end,
    Code = code,
    CodeBlock = code,
    RawInline = raw,
    RawBlock = raw,
    Math = function(el)
      el.text = restore(el.text):gsub(OPENER, '{{ <')
      return el
    end,
    Header = attributes,
    Div = container,
    Span = container,
    Link = function(el)
      el.target = url(el.target)
      return attributes(el)
    end,
    Image = function(el)
      el.src = url(el.src)
      return attributes(el)
    end,
  }).content
end

--- Parse the URI fragment into a line range, section/div ID, or nothing.
--- Accepts:
---   * `L10`        single line.
---   * `L10-20`     inclusive line range.
---   * `L10-L20`    inclusive line range (either form of the closing marker).
---   * `<id>`       header or div identifier.
--- @param fragment string|nil Fragment after `#`
--- @return string|nil identifier, integer|nil line_start, integer|nil line_end
local function parse_fragment(fragment)
  if fragment == nil or fragment == '' then
    return nil, nil, nil
  end
  --- @type integer|nil, integer|nil Parsed line bounds.
  local line_start, line_end
  line_start, line_end = fragment:match('^[Ll](%d+)%-[Ll]?(%d+)$')
  if line_start and line_end then
    return nil, tonumber(line_start), tonumber(line_end)
  end
  local single = fragment:match('^[Ll](%d+)$')
  if single then
    --- @type integer Single-line bound.
    local n = tonumber(single)
    return nil, n, n
  end
  return fragment, nil, nil
end

--- Slice the raw contents by 1-based inclusive line range.
--- @param contents string Raw file contents
--- @param line_start integer First line (1-based)
--- @param line_end integer Last line (1-based)
--- @return string|nil Joined slice, or nil if range is empty
local function slice_by_lines(contents, line_start, line_end)
  if line_start > line_end then
    return nil
  end
  --- @type table<integer, string> Collected lines from the slice.
  local lines = {}
  --- @type integer Current 1-based line counter.
  local i = 0
  for line in (contents .. '\n'):gmatch('([^\n]*)\n') do
    i = i + 1
    if i >= line_start and i <= line_end then
      lines[#lines + 1] = line
    end
    if i > line_end then
      break
    end
  end
  if #lines == 0 then
    return nil
  end
  return table.concat(lines, '\n')
end

--- Compute the longest leading whitespace prefix common to all non-blank lines.
--- @param text string Code-block content
--- @return integer Common indent width in characters
local function common_indent(text)
  --- @type integer|nil Minimum leading space found so far.
  local min_indent
  for line in (text .. '\n'):gmatch('([^\n]*)\n') do
    if line:match('%S') then
      --- @type string Leading whitespace of this line.
      local indent = line:match('^(%s*)') or ''
      --- @type integer Length of leading whitespace.
      local len = #indent
      if min_indent == nil or len < min_indent then
        min_indent = len
      end
    end
  end
  return min_indent or 0
end

--- Dedent code-block content by stripping the common leading indent.
--- @param text string Code-block content
--- @return string Dedented text
local function dedent_text(text)
  if text == nil or text == '' then
    return text or ''
  end
  --- @type integer Width to strip from each line.
  local width = common_indent(text)
  if width == 0 then
    return text
  end
  --- @type table<integer, string> Lines with indent removed.
  local lines = {}
  for line in (text .. '\n'):gmatch('([^\n]*)\n') do
    if #line >= width then
      lines[#lines + 1] = line:sub(width + 1)
    else
      lines[#lines + 1] = line
    end
  end
  -- When the input ends in a newline the sentinel produces an extra empty
  -- entry; drop it so the rejoined output preserves the original line count.
  if lines[#lines] == '' then
    table.remove(lines)
  end
  return table.concat(lines, '\n')
end

--- Walk blocks and dedent every CodeBlock's text (returns new block list).
--- Walks a wrapping Div with `Div:walk`, which Quarto 1 and Quarto 2 both
--- support, so nested CodeBlocks (in BlockQuotes, Divs, etc.) are also dedented.
--- @param blocks table<integer, table> Pandoc blocks to process
--- @return table<integer, table> Blocks with code dedented
local function dedent_code_blocks(blocks)
  if blocks == nil then
    return {}
  end
  --- @type table Walked wrapper Div with dedented CodeBlocks inside.
  local walked = pandoc.Div(blocks):walk({
    CodeBlock = function(cb)
      cb.text = dedent_text(cb.text)
      return cb
    end
  })
  return walked.content
end

--- Parse a kwarg into a boolean, accepting `true`/`false`/`1`/`0`/`yes`/`no`.
--- @param value any Raw kwarg value
--- @return boolean|nil Parsed boolean, or nil when the value is empty
local function parse_bool(value)
  if value == nil then
    return nil
  end
  --- @type string Stringified kwarg.
  local s = pandoc.utils.stringify(value)
  if s == '' then
    return nil
  end
  s = s:lower()
  if s == 'true' or s == '1' or s == 'yes' then
    return true
  end
  if s == 'false' or s == '0' or s == 'no' then
    return false
  end
  return nil
end

--- @type boolean Whether the unprocessed-content warning was already given.
local warned_unprocessed = false

--- Parse blocks from raw markdown, dispatching on `.qmd` vs `.md/.markdown`.
--- For Markdown files, every shortcode in the source is escaped first so it
--- renders as literal text (Quarto would otherwise reinterpret it).
--- For a remote file, no shortcode runs unless the document asks for it.
--- Quarto 2 shows every shortcode of an included file as text.
--- @param source string Raw markdown source
--- @param uri string Source URI, used to detect `.qmd` and remote files
--- @param run_remote boolean Whether a remote file may run its shortcodes
--- @return table Parsed Pandoc blocks
local function parse_blocks(source, uri, run_remote)
  local hidden = not runs_included_shortcodes()
  local disarm = hidden or (is_remote(uri) and not run_remote)
  local reveal
  if hidden then
    source, reveal = hide_shortcodes(source)
  elseif disarm then
    source = break_shortcodes(source)
  end
  local blocks
  if uri:lower():match('%.qmd$') then
    local reason
    blocks, reason = engine.string_to_blocks(source)
    if reason and not warned_unprocessed then
      warned_unprocessed = true
      log.log_warning(EXTENSION_NAME, 'Included .qmd content is parsed as plain Markdown: ' .. reason .. '.')
    end
  else
    blocks = pandoc.read(disarm and source or escape_shortcodes(source)).blocks
  end
  if reveal then
    blocks = reveal(blocks)
  end
  return disarm and disarm_blocks(blocks) or blocks
end

--- Parsed blocks of an included source, and the custom nodes already given out.
--- Keyed by URI, with a `#` suffix for the source without its front matter.
--- @type table<string, {blocks: table, used: table<string, boolean>}>
local parsed_cache = {}

--- Record the Quarto custom nodes (figures, theorems, callouts) in the blocks.
--- A copy of a custom node shares its data with the original, so Quarto numbers
--- two copies as one. Each parsed node must therefore be given out only once.
--- @param blocks table Pandoc blocks about to be included
--- @param used table<string, boolean> Identifiers of the nodes given out so far
--- @return boolean True if one of the nodes was given out before
local function claim_custom_nodes(blocks, used)
  local repeated = false
  local function claim(el)
    local id = el.attributes.__quarto_custom_id
    if id then
      repeated = repeated or used[id] == true
      used[id] = true
    end
  end
  pandoc.Div(blocks):walk({ Div = claim, Span = claim })
  return repeated
end

--- Get the blocks of a whole file, a section, or a div. The file is parsed once,
--- and again only if the blocks hold a custom node that an earlier call used.
--- @param contents string Raw file contents
--- @param uri string Source URI
--- @param element_id string|nil Section or div identifier, or nil for the whole file
--- @param run_remote boolean Whether a remote file may run its shortcodes
--- @return pandoc.Blocks|nil Blocks owned by the caller, or nil if the identifier is not found
local function select_blocks(contents, uri, element_id, run_remote)
  local key = uri .. (element_id and '#' or '')
  local entry = parsed_cache[key]
  local reused = entry ~= nil
  if not entry then
    local source = element_id and strip_yaml_frontmatter(contents) or contents
    entry = { blocks = parse_blocks(source, uri, run_remote), used = {} }
    parsed_cache[key] = entry
  end

  local blocks = entry.blocks
  if element_id then
    blocks = content.extract_section(blocks, element_id, true)
      or content.extract_div(entry.blocks, element_id, false)
    if not blocks then
      return nil
    end
  end

  if claim_custom_nodes(blocks, entry.used) and reused then
    parsed_cache[key] = nil
    return select_blocks(contents, uri, element_id, run_remote)
  end

  -- A later filter can change a block in place, so the cache keeps its own.
  return pandoc.Blocks(blocks):map(function(block)
    return block:clone()
  end)
end

--- Includes external content or a section/div from a file into a Pandoc document.
--- Supports including entire markdown files, specific sections identified by header IDs,
--- divs identified by their IDs, or a line range (`#L<start>-<end>` or `#L<n>`).
--- For `.qmd` files, uses Quarto's `string_to_blocks` parser.
--- For other markdown files, uses Pandoc's reader with shortcode escaping.
---
--- @param args table Arguments array where first element is the file URI (with optional #id or #L<n>-<m>)
--- @param kwargs table Named keyword arguments (shift-heading-level-by, shift, dedent)
--- @param _meta table Document metadata (unused)
--- @param _raw_args table Raw arguments (unused)
--- @param _context table Context information (unused)
--- @return table Included content blocks or an empty table on error
--- @usage {{< external path/to/file.md#section-id >}}
--- @usage {{< external path/to/file.md#div-id >}}
--- @usage {{< external path/to/file.md#L10-20 >}}
--- @usage {{< external path/to/file.md dedent=true >}}
local function include_external(args, kwargs, _meta, _raw_args, _context)
  -- The checker reports a missing file argument itself, so the guard stays
  -- silent then. It speaks only when the checker had no schema to check against.
  if not checker:call('external', args, kwargs) then
    return {}
  end

  if #args == 0 then
    log.log_warning(
      EXTENSION_NAME,
      'The external shortcode requires a file path as its first argument. Nothing was included.'
    )
    return {}
  end

  --- @type string File URI to include
  local uri = pandoc.utils.stringify(args[1])
  --- @type string|nil Raw fragment after `#`, if present
  local fragment = nil
  --- @type integer|nil Position of hash character in URI
  local hash_index = uri:find('#')
  if hash_index then
    fragment = uri:sub(hash_index + 1)
    uri = uri:sub(1, hash_index - 1)
  end

  --- @type string|nil Section or div identifier from fragment
  --- @type integer|nil First requested line (1-based, inclusive)
  --- @type integer|nil Last requested line (1-based, inclusive)
  local element_id, line_start, line_end = parse_fragment(fragment)

  --- @type integer|nil Heading level shift amount
  local shift = nil
  --- @type string Raw shift value from kwargs.
  --- Quarto passes an empty Inlines list for an attribute the author did not
  --- write, and an empty list is truthy in Lua, so `a or b` always stops at
  --- the first name and the `shift` alias is never read. Each candidate is
  --- stringified and tested for emptiness instead.
  local shift_value = ''
  for _, key in ipairs({ 'shift-heading-level-by', 'shift' }) do
    if shift_value == '' then
      shift_value = pandoc.utils.stringify(kwargs[key] or '')
    end
  end
  if shift_value ~= '' then
    shift = tonumber(shift_value)
    if shift == nil then
      log.log_warning(
        EXTENSION_NAME,
        'Invalid shift-heading-level-by value \'' .. shift_value .. '\'. ' ..
        'Expected an integer. Headings will not be shifted.'
      )
    else
      -- Normalise to integer so floats like 1.5 do not silently round.
      if shift ~= math.floor(shift) then
        log.log_warning(
          EXTENSION_NAME,
          'shift-heading-level-by value \'' .. shift_value .. '\' is not an integer. ' ..
          'Truncating towards zero.'
        )
        shift = (shift < 0) and math.ceil(shift) or math.floor(shift)
      end
      if math.abs(shift) > MAX_SHIFT_MAGNITUDE then
        log.log_warning(
          EXTENSION_NAME,
          'shift-heading-level-by value \'' .. shift_value .. '\' is outside the sensible ' ..
          'range [-' .. MAX_SHIFT_MAGNITUDE .. ', ' .. MAX_SHIFT_MAGNITUDE .. ']. ' ..
          'Out-of-range headings will be capped (at h6) or demoted to bold paragraphs (below h1).'
        )
      end
    end
  end

  --- @type boolean|nil Whether to dedent CodeBlock contents in included blocks.
  local dedent = parse_bool(kwargs['dedent'])

  -- Use validation module to check markdown extension
  if not validation.is_markdown(uri) then
    log.log_warning(
      EXTENSION_NAME,
      'Only markdown files (.md, .markdown, .qmd) are supported. ' ..
      'The file \'' .. uri .. '\' will not be included.'
    )
    return {}
  end

  --- @type string|nil Contents of the fetched file
  local contents = fetch_contents(uri)
  if not contents then
    log.log_error(
      EXTENSION_NAME,
      'Could not open file \'' .. uri .. '\'. ' ..
      'Please check that the file path is correct and the file is accessible.'
    )
    return {}
  end

  -- The schema reads the value, so a value that is not a boolean keeps the default.
  local run_remote = checker:option('remote-shortcodes') == true

  --- @type pandoc.Blocks|nil Blocks to include.
  local blocks

  -- Line-range request: slice raw text first, then parse the slice.
  if line_start and line_end then
    --- @type string|nil Raw slice between line_start and line_end (inclusive).
    local slice = slice_by_lines(contents, line_start, line_end)
    if slice == nil then
      log.log_error(
        EXTENSION_NAME,
        'Line range \'L' .. line_start .. '-' .. line_end .. '\' is empty in \'' .. uri .. '\'. ' ..
        'Check that the file has at least ' .. line_end .. ' lines and that start <= end.'
      )
      return {}
    end
    blocks = parse_blocks(slice, uri, run_remote)
  else
    blocks = select_blocks(contents, uri, element_id, run_remote)
    if not blocks then
      log.log_error(
        EXTENSION_NAME,
        'Section or div \'#' .. element_id .. '\' not found in \'' .. uri .. '\'. ' ..
        'Please check that the identifier matches a header or div in the file, ' ..
        'or use \'#L<start>-<end>\' for a line range.'
      )
      return {}
    end
  end

  if dedent then
    blocks = dedent_code_blocks(blocks)
  end
  if shift then
    blocks = header_utils.shift_headers(blocks, shift)
  end
  return pandoc.Blocks(blocks)
end

--- Module export table.
--- Defines the shortcode available to Quarto for including external content.
--- `check.shortcode` checks the document options once and renders nothing when
--- `extensions.external.enabled` is false.
--- @type table<string, function>
return {
  ['external'] = check.shortcode(checker, include_external)
}
