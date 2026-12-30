-- Count the Markdown parses of the included `.qmd` sources on a page.
local count = 0
local string_to_blocks = quarto.utils.string_to_blocks
quarto.utils.string_to_blocks = function(source)
  count = count + 1
  return string_to_blocks(source)
end

return {
  Pandoc = function(doc)
    doc.blocks:insert(pandoc.Para('Parses: ' .. count))
    return doc
  end
}
