-- Count the Markdown parses of the included `.qmd` sources on a page.
local count = 0
local string_to_blocks = quarto.utils.string_to_blocks
quarto.utils.string_to_blocks = function(source)
  -- The extension parses an empty text once to tell which Quarto runs it.
  if source ~= '' then
    count = count + 1
  end
  return string_to_blocks(source)
end

return {
  Pandoc = function(doc)
    doc.blocks:insert(pandoc.Para('Parses: ' .. count))
    return doc
  end
}
