## Docs token layer + token->CSS emitter (M1 + Metacraft 10/10 DTCG upgrade).
##
## Supports both light-primary (default `defaultMode = thLight`, byte-identical
## to M1) and dark-primary (`defaultMode = thDark`), plus `[data-density]`
## (`compact` | `comfortable` | `spacious`) spacing variable blocks from
## `codetracer-design-system/space/space.json`.
## Pure string work; identical on the C and JS targets.

import std/[json, strutils]
import isonim/theming/dtcg
import ./theme_vm

type
  BindingKind* = enum
    bkLiteral   ## a docs-specific literal (hex, font stack, shadow, ...)
    bkToken     ## a dotted design-system token key, resolved via a TokenSet

  Binding* = object
    kind*: BindingKind
    light*: string
    dark*: string

  DensityVar* = object
    name*: string
    compact*: string
    comfortable*: string
    spacious*: string

  DocsTokenLayer* = object
    fontFaces*: string
    vars*: seq[tuple[name: string, binding: Binding]]
    densityVars*: seq[DensityVar]

proc literal*(light, dark: string): Binding =
  Binding(kind: bkLiteral, light: light, dark: dark)

proc literal*(value: string): Binding =
  Binding(kind: bkLiteral, light: value, dark: value)

proc token*(lightKey, darkKey: string): Binding =
  Binding(kind: bkToken, light: lightKey, dark: darkKey)

proc add*(layer: var DocsTokenLayer, name: string, binding: Binding) =
  layer.vars.add (name, binding)

proc addDensity*(layer: var DocsTokenLayer, name, compact, comfortable, spacious: string) =
  layer.densityVars.add DensityVar(name: name, compact: compact,
    comfortable: comfortable, spacious: spacious)

proc parseBindingSide(node: JsonNode): string =
  if node.hasKey("literal"): node["literal"].getStr
  elif node.hasKey("token"): node["token"].getStr
  else: raise newException(ValueError,
    "docs token layer: a binding side must have a 'literal' or 'token' key")

proc loadDocsTokenLayer*(jsonText: string): DocsTokenLayer =
  let doc = parseJson(jsonText)
  if doc.hasKey("fontFaces"):
    result.fontFaces = doc["fontFaces"].getStr
  if not doc.hasKey("vars"):
    raise newException(ValueError, "docs token layer: missing 'vars'")
  for name, spec in doc["vars"]:
    let kindLight = spec["light"].hasKey("token")
    let kindDark = spec["dark"].hasKey("token")
    if kindLight and kindDark:
      result.vars.add (name, token(parseBindingSide(spec["light"]), parseBindingSide(spec["dark"])))
    else:
      result.vars.add (name, literal(parseBindingSide(spec["light"]), parseBindingSide(spec["dark"])))
  if doc.hasKey("densityVars") and doc["densityVars"].kind == JObject:
    for name, dSpec in doc["densityVars"]:
      result.densityVars.add DensityVar(
        name: name,
        compact: dSpec["compact"].getStr,
        comfortable: dSpec["comfortable"].getStr,
        spacious: dSpec["spacious"].getStr)

proc valueFor*(ts: TokenSet, b: Binding, dark: bool): string =
  let raw = if dark: b.dark else: b.light
  case b.kind
  of bkLiteral: raw
  of bkToken: ts.resolve(raw)

proc emitBlock(layer: DocsTokenLayer, ts: TokenSet, dark: bool,
               indent: string): string =
  for (name, binding) in layer.vars:
    result.add indent & name & ": " & valueFor(ts, binding, dark) & ";\n"

proc emitDensityBlock(layer: DocsTokenLayer; mode: Density; indent: string): string =
  for dv in layer.densityVars:
    let v = case mode
      of dnCompact: dv.compact
      of dnComfortable: dv.comfortable
      of dnSpacious: dv.spacious
    result.add indent & dv.name & ": " & v & ";\n"

proc emitTokensCss*(layer: DocsTokenLayer, ts: TokenSet = TokenSet();
                    defaultMode: Theme = thLight): string =
  ## Emits the docs token layer as CSS.
  ## When `defaultMode == thLight` (default) and `densityVars` is empty, the
  ## output is byte-for-byte identical to M1: `:root` light, `[data-theme="dark"]`,
  ## and `@media (prefers-color-scheme: dark) { :root:not([data-theme="light"]) }`.
  ## When `defaultMode == thDark`, `:root` emits the dark block, `[data-theme="light"]`
  ## and `@media (prefers-color-scheme: light) { :root:not([data-theme="dark"]) }`
  ## emit light, and `[data-theme="dark"]` explicitly restores dark.
  if layer.fontFaces.len > 0:
    result.add layer.fontFaces.strip(leading = false) & "\n\n"

  if defaultMode == thLight:
    result.add ":root {\n"
    result.add emitBlock(layer, ts, dark = false, indent = "  ")
    if layer.densityVars.len > 0:
      result.add emitDensityBlock(layer, dnComfortable, indent = "  ")
    result.add "}\n\n"

    result.add "[data-theme=\"dark\"] {\n"
    result.add emitBlock(layer, ts, dark = true, indent = "  ")
    result.add "}\n\n"

    result.add "@media (prefers-color-scheme: dark) {\n"
    result.add "  :root:not([data-theme=\"light\"]) {\n"
    result.add emitBlock(layer, ts, dark = true, indent = "    ")
    result.add "  }\n"
    result.add "}\n"
  else:
    result.add ":root {\n"
    result.add "  color-scheme: dark;\n"
    result.add emitBlock(layer, ts, dark = true, indent = "  ")
    if layer.densityVars.len > 0:
      result.add emitDensityBlock(layer, dnComfortable, indent = "  ")
    result.add "}\n\n"

    result.add ":root[data-theme=\"light\"] {\n"
    result.add "  color-scheme: light;\n"
    result.add emitBlock(layer, ts, dark = false, indent = "  ")
    result.add "}\n\n"

    result.add "@media (prefers-color-scheme: light) {\n"
    result.add "  :root:not([data-theme=\"dark\"]) {\n"
    result.add "    color-scheme: light;\n"
    result.add emitBlock(layer, ts, dark = false, indent = "    ")
    result.add "  }\n"
    result.add "}\n\n"

    result.add ":root[data-theme=\"dark\"] {\n"
    result.add "  color-scheme: dark;\n"
    result.add emitBlock(layer, ts, dark = true, indent = "  ")
    result.add "}\n"

  if layer.densityVars.len > 0:
    result.add "\n[data-density=\"compact\"] {\n"
    result.add emitDensityBlock(layer, dnCompact, indent = "  ")
    result.add "}\n\n"
    result.add "[data-density=\"spacious\"] {\n"
    result.add emitDensityBlock(layer, dnSpacious, indent = "  ")
    result.add "}\n"

proc fixtureDocsTokenLayer*(): DocsTokenLayer =
  result.fontFaces =
    "@font-face {\n" &
    "  font-family: \"Geist\";\n" &
    "  font-style: normal;\n" &
    "  font-weight: 400;\n" &
    "  font-display: swap;\n" &
    "  src: url(/assets/fonts/Geist-Regular.woff2) format(\"woff2\");\n" &
    "}"
  result.add "--docs-font-sans", literal("\"Geist\", ui-sans-serif, system-ui, sans-serif")
  result.add "--docs-bg", literal("#f0eeea", "#161719")
  result.add "--docs-bg-raised", literal("#e7e5e1", "#1c1f26")
  result.add "--docs-fg", literal("#1a1d23", "#e7e9ee")
  result.add "--docs-fg-muted", literal("#5b6270", "#9aa2b1")
  result.add "--docs-border", literal("#e2e5ea", "#2c313c")
  result.add "--docs-accent", literal("#2f6feb", "#6ea8ff")
  result.add "--docs-accent-fg", literal("#ffffff", "#0b1220")
  result.add "--docs-link", literal("#2f6feb", "#6ea8ff")
  result.add "--docs-code-bg", literal("#f6f8fa", "#1c1f26")
  result.add "--docs-code-fg", literal("#282a2d", "#ff9d8a")
  result.add "--docs-focus-ring", literal("#2f6feb", "#6ea8ff")
  result.add "--docs-admonition-note-border", literal("#2f6feb", "#2f6feb")
  result.add "--docs-admonition-note-bg", literal("#eef4ff", "#16233d")
  result.add "--docs-admonition-tip-border", literal("#1a8754", "#1a8754")
  result.add "--docs-admonition-tip-bg", literal("#eafaf1", "#113321")
  result.add "--docs-admonition-warning-border", literal("#b8860b", "#b8860b")
  result.add "--docs-admonition-warning-bg", literal("#fff8e6", "#332a10")
  result.add "--docs-admonition-danger-border", literal("#cc3333", "#cc3333")
  result.add "--docs-admonition-danger-bg", literal("#fdeeee", "#3a1717")
