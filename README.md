# External Extension for Quarto

`external` is an extension for Quarto that provides a shortcode to include markdown from another file or a URL, whole or by section, div, or line range.

## Installation

```bash
quarto add mcanouil/quarto-external@1.10.1
```

This will install the extension under the `_extensions` subdirectory.

If you're using version control, you will want to check in this directory.

## Turning it off

Set `enabled: false` under `extensions.external` to switch the extension off.
Do this in the front matter of one page, or in `_quarto.yml` for a whole project.

```yaml
extensions:
  external:
    enabled: false
```

A page with the switch off includes nothing.
The default is `true`.

## Remote files

A remote file is trusted like the content of the page.
By default, it shows its shortcodes as text.
To run the shortcodes of remote `.qmd` files, set `remote-shortcodes: true` under `extensions.external`.
See [Remote files](https://m.canouil.dev/quarto-external/reference.html#remote-files).

## Documentation

The full documentation lives at <https://m.canouil.dev/quarto-external/>: every fragment form, heading shifting, dedenting, and the validation rules.

[`example.qmd`](example.qmd) is a short, standalone starting point you can copy.

> [!NOTE]
> Using external content breaks the fully reproducible and self-contained nature of Quarto projects, as documents become dependent on external sources that may change or become unavailable.

## Licence

[MIT](https://github.com/mcanouil/quarto-external?tab=MIT-1-ov-file#readme).
