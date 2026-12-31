Text {{< env EXTERNAL_TEST_VALUE >}} and {{<env EXTERNAL_TEST_VALUE>}} and {{{< env ESCAPED >}}} and {{% env PERCENT %}}.

Title {{< meta title >}}, {{<meta title>}}, {{{< meta title >}}} and {{% meta title %}}.

Code `{{<env EXTERNAL_TEST_VALUE>}}` and [link](https://example.org/{{< env EXTERNAL_TEST_VALUE >}}).

```
{{< env EXTERNAL_TEST_VALUE "{x}" >}}
{{< env
EXTERNAL_TEST_VALUE >}}
```

## About {{< meta title >}}

## Heading {#part title="{{< env EXTERNAL_TEST_VALUE >}}"}

[Entity]{title="{{&lt; env EXTERNAL_TEST_VALUE >}}"} and $x {{< env EXTERNAL_TEST_VALUE >}}$.

<p>{{< env EXTERNAL_TEST_VALUE >}}</p>

[[]{.quarto-shortcode__-param data-is-shortcode="1" data-value="env"}[]{.quarto-shortcode__-param data-is-shortcode="1" data-value="EXTERNAL_TEST_VALUE"}]{.quarto-shortcode__ data-is-shortcode="1" data-raw="x"}

{{< external included.md >}}

[titled](https://example.org/ "{{< env EXTERNAL_TEST_VALUE >}}") ![image](none.png){alt="{{<env EXTERNAL_TEST_VALUE>}}"} and {{< meta {{< env EXTERNAL_TEST_VALUE >}} >}}.

Note[^n].

[^n]: See {{< env EXTERNAL_TEST_VALUE >}} and `{{<env EXTERNAL_TEST_VALUE>}}`.
