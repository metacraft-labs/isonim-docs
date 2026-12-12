## isonim-docs Layer 3 — typed `SpecNode` IR and lossless dual-target JSON/YAML
## parser shared by OpenAPI 3.0/3.1/3.2 and OpenRPC / MCP / DAP ingestion.
##
## Pure `std/[strutils, json]`, zero `std/os` or C-only imports — compiles and
## runs identically on both `nim c` and `nim js`.
##
## Preserves exact JSON scalar types (`snkNull`, `snkBool`, `snkNumber`,
## `snkString`) so `null` vs `""`, `true` vs `"true"`, and `0` vs `"0"` are
## never conflated. The pure YAML-subset parser supports:
##  * nested block maps and sequences,
##  * multiline block scalars (`|`, `|-`, `|+`, `>`, `>-`, `>+`),
##  * quote-aware flow sequences `[...]` and flow maps `{...}` (handling
##    commas, colons, and nested brackets inside quoted strings),
##  * typed unquoted scalars vs explicit string-typed quoted scalars.

import std/[strutils, json, tables]

type
  SpecNodeKind* = enum
    snkNull
    snkBool
    snkNumber
    snkString
    snkSeq
    snkMap

  SpecNode* = ref object
    case kind*: SpecNodeKind
    of snkNull: discard
    of snkBool: boolVal*: bool
    of snkNumber: numText*: string
    of snkString: strVal*: string
    of snkSeq: items*: seq[SpecNode]
    of snkMap: fields*: seq[tuple[key: string, val: SpecNode]]

proc newNullNode*(): SpecNode = SpecNode(kind: snkNull)
proc newBoolNode*(v: bool): SpecNode = SpecNode(kind: snkBool, boolVal: v)
proc newNumberNode*(s: string): SpecNode = SpecNode(kind: snkNumber, numText: s)
proc newStringNode*(s: string): SpecNode = SpecNode(kind: snkString, strVal: s)

proc isScalar*(node: SpecNode): bool =
  node != nil and node.kind in {snkNull, snkBool, snkNumber, snkString}

proc getField*(node: SpecNode; key: string): SpecNode =
  if node == nil or node.kind != snkMap: return nil
  for f in node.fields:
    if f.key == key: return f.val
  nil

proc hasField*(node: SpecNode; key: string): bool =
  getField(node, key) != nil

proc scalarStr*(node: SpecNode): string =
  ## Coerces any scalar node to a display string (`snkNull` -> "").
  if node == nil: return ""
  case node.kind
  of snkNull: ""
  of snkBool: (if node.boolVal: "true" else: "false")
  of snkNumber: node.numText
  of snkString: node.strVal
  of snkSeq, snkMap: ""

proc fieldStr*(node: SpecNode; key: string): string =
  scalarStr(getField(node, key))

proc fieldBool*(node: SpecNode; key: string; defaultVal = false): bool =
  let f = getField(node, key)
  if f == nil: return defaultVal
  case f.kind
  of snkBool: f.boolVal
  of snkString: f.strVal.toLowerAscii() == "true"
  of snkNumber: f.numText != "0"
  else: defaultVal

proc fieldInt*(node: SpecNode; key: string; defaultVal = -1): int =
  let f = getField(node, key)
  if f == nil: return defaultVal
  case f.kind
  of snkNumber:
    try: parseInt(f.numText)
    except ValueError: defaultVal
  of snkString:
    try: parseInt(f.strVal.strip())
    except ValueError: defaultVal
  else: defaultVal

proc escapeJsonLit*(s: string): string =
  result = "\""
  for c in s:
    case c
    of '"': result.add "\\\""
    of '\\': result.add "\\\\"
    of '\b': result.add "\\b"
    of '\f': result.add "\\f"
    of '\n': result.add "\\n"
    of '\r': result.add "\\r"
    of '\t': result.add "\\t"
    else:
      if ord(c) < 0x20:
        result.add "\\u" & toHex(ord(c), 4).toLowerAscii()
      else:
        result.add c
  result.add "\""

proc toJsonLiteral*(node: SpecNode): string =
  ## Renders a `SpecNode` back into a canonical compact JSON literal,
  ## preserving `null` vs `""`, `true` vs `"true"`, `0` vs `"0"`.
  if node == nil: return "null"
  case node.kind
  of snkNull: "null"
  of snkBool: (if node.boolVal: "true" else: "false")
  of snkNumber: node.numText
  of snkString: escapeJsonLit(node.strVal)
  of snkSeq:
    var parts: seq[string] = @[]
    for it in node.items:
      parts.add toJsonLiteral(it)
    "[" & parts.join(", ") & "]"
  of snkMap:
    var parts: seq[string] = @[]
    for f in node.fields:
      parts.add escapeJsonLit(f.key) & ": " & toJsonLiteral(f.val)
    "{" & parts.join(", ") & "}"

proc toPrettyJson*(node: SpecNode; indent = 0): string =
  if node == nil: return "null"
  let pad = " ".repeat(indent)
  let innerPad = " ".repeat(indent + 2)
  case node.kind
  of snkNull, snkBool, snkNumber, snkString:
    toJsonLiteral(node)
  of snkSeq:
    if node.items.len == 0: return "[]"
    var parts: seq[string] = @[]
    for it in node.items:
      parts.add innerPad & toPrettyJson(it, indent + 2)
    "[\n" & parts.join(",\n") & "\n" & pad & "]"
  of snkMap:
    if node.fields.len == 0: return "{}"
    var parts: seq[string] = @[]
    for f in node.fields:
      parts.add innerPad & escapeJsonLit(f.key) & ": " & toPrettyJson(f.val, indent + 2)
    "{\n" & parts.join(",\n") & "\n" & pad & "}"

# --- JSON -> SpecNode -----------------------------------------------------

proc jsonToSpecNode*(n: JsonNode): SpecNode =
  if n == nil: return newNullNode()
  case n.kind
  of JObject:
    result = SpecNode(kind: snkMap)
    for key, val in n.fields:
      result.fields.add (key, jsonToSpecNode(val))
  of JArray:
    result = SpecNode(kind: snkSeq)
    for item in n.items:
      result.items.add jsonToSpecNode(item)
  of JString: result = newStringNode(n.getStr())
  of JInt: result = newNumberNode($n.getInt())
  of JFloat:
    let f = n.getFloat()
    result = newNumberNode($f)
  of JBool: result = newBoolNode(n.getBool())
  of JNull: result = newNullNode()

# --- Pure dual-target YAML-subset parser ----------------------------------

proc stripInlineComment(line: string): string =
  var inSingle = false
  var inDouble = false
  var i = 0
  while i < line.len:
    let c = line[i]
    if inDouble and c == '\\' and i + 1 < line.len:
      i += 2
      continue
    if c == '\'' and not inDouble: inSingle = not inSingle
    elif c == '"' and not inSingle: inDouble = not inDouble
    elif c == '#' and not inSingle and not inDouble:
      if i == 0 or line[i - 1] in {' ', '\t'}:
        return line[0 ..< i]
    inc i
  line

proc unescapeDoubleQuoted(s: string): string =
  var i = 0
  while i < s.len:
    if s[i] == '\\' and i + 1 < s.len:
      case s[i + 1]
      of 'n': result.add '\n'
      of 'r': result.add '\r'
      of 't': result.add '\t'
      of '"': result.add '"'
      of '\\': result.add '\\'
      of '/': result.add '/'
      else: result.add s[i + 1]
      i += 2
    else:
      result.add s[i]
      inc i

proc unescapeSingleQuoted(s: string): string =
  var i = 0
  while i < s.len:
    if s[i] == '\'' and i + 1 < s.len and s[i + 1] == '\'':
      result.add '\''
      i += 2
    else:
      result.add s[i]
      inc i

proc isNumericLiteral(s: string): bool =
  if s.len == 0: return false
  var i = 0
  if s[i] == '-':
    inc i
    if i >= s.len: return false
  var hasDigits = false
  while i < s.len and s[i] in {'0'..'9'}:
    hasDigits = true
    inc i
  if not hasDigits: return false
  if i < s.len and s[i] == '.':
    inc i
    var fracDigits = false
    while i < s.len and s[i] in {'0'..'9'}:
      fracDigits = true
      inc i
    if not fracDigits: return false
  if i < s.len and s[i] in {'e', 'E'}:
    inc i
    if i < s.len and s[i] in {'+', '-'}: inc i
    var expDigits = false
    while i < s.len and s[i] in {'0'..'9'}:
      expDigits = true
      inc i
    if not expDigits: return false
  i == s.len

proc parseTypedScalar*(raw: string): SpecNode =
  let t = raw.strip()
  if t.len == 0:
    return newStringNode("")
  if t.len >= 2 and t[0] == '"' and t[^1] == '"':
    return newStringNode(unescapeDoubleQuoted(t[1 ..< t.len - 1]))
  if t.len >= 2 and t[0] == '\'' and t[^1] == '\'':
    return newStringNode(unescapeSingleQuoted(t[1 ..< t.len - 1]))
  let low = t.toLowerAscii()
  if low == "null" or t == "~":
    return newNullNode()
  if low == "true":
    return newBoolNode(true)
  if low == "false":
    return newBoolNode(false)
  if isNumericLiteral(t):
    return newNumberNode(t)
  newStringNode(t)

proc unquoteKey(s: string): string =
  let t = s.strip()
  if t.len >= 2 and t[0] == '"' and t[^1] == '"':
    return unescapeDoubleQuoted(t[1 ..< t.len - 1])
  if t.len >= 2 and t[0] == '\'' and t[^1] == '\'':
    return unescapeSingleQuoted(t[1 ..< t.len - 1])
  t

proc splitFlowItems(inner: string): seq[string] =
  ## Splits a YAML flow sequence/map body on top-level commas, respecting
  ## single/double quotes (with escapes) and nested `[...]` / `{...}`.
  var cur = ""
  var depth = 0
  var inSingle = false
  var inDouble = false
  var i = 0
  while i < inner.len:
    let c = inner[i]
    if inDouble:
      cur.add c
      if c == '\\' and i + 1 < inner.len:
        inc i
        cur.add inner[i]
      elif c == '"':
        inDouble = false
    elif inSingle:
      cur.add c
      if c == '\'' and i + 1 < inner.len and inner[i + 1] == '\'':
        inc i
        cur.add inner[i]
      elif c == '\'':
        inSingle = false
    else:
      case c
      of '"': inDouble = true; cur.add c
      of '\'': inSingle = true; cur.add c
      of '[', '{': inc depth; cur.add c
      of ']', '}':
        if depth > 0: dec depth
        cur.add c
      of ',':
        if depth == 0:
          result.add cur.strip()
          cur = ""
        else:
          cur.add c
      else:
        cur.add c
    inc i
  let tail = cur.strip()
  if tail.len > 0:
    result.add tail

proc findFlowColon(kv: string): int =
  ## Finds the top-level `:` separating key and value in a flow map item,
  ## ignoring colons inside quoted keys.
  var inSingle = false
  var inDouble = false
  var i = 0
  while i < kv.len:
    let c = kv[i]
    if inDouble:
      if c == '\\' and i + 1 < kv.len:
        i += 2
        continue
      if c == '"': inDouble = false
    elif inSingle:
      if c == '\'' and i + 1 < kv.len and kv[i + 1] == '\'':
        i += 2
        continue
      if c == '\'': inSingle = false
    else:
      if c == '"': inDouble = true
      elif c == '\'': inSingle = true
      elif c == ':':
        return i
    inc i
  -1

proc parseScalarOrFlow*(rest: string): SpecNode =
  let t = rest.strip()
  if t.len >= 2 and t[0] == '[' and t[^1] == ']':
    result = SpecNode(kind: snkSeq)
    let inner = t[1 ..< t.len - 1].strip()
    if inner.len > 0:
      for part in splitFlowItems(inner):
        result.items.add parseScalarOrFlow(part)
  elif t.len >= 2 and t[0] == '{' and t[^1] == '}':
    result = SpecNode(kind: snkMap)
    let inner = t[1 ..< t.len - 1].strip()
    if inner.len > 0:
      for part in splitFlowItems(inner):
        let ci = findFlowColon(part)
        if ci >= 0:
          let k = unquoteKey(part[0 ..< ci])
          let v = part[ci + 1 .. ^1].strip()
          result.fields.add (k, parseScalarOrFlow(v))
  else:
    result = parseTypedScalar(t)

type
  YamlRawLine = object
    indent: int
    text: string      ## stripped of inline comments & leading/trailing ws
    rawText: string   ## original line without trailing \r (for block scalars)
    isBlank: bool

proc findMappingColon(text: string): int =
  ## Finds `:` followed by space or end-of-line outside of quotes.
  var inSingle = false
  var inDouble = false
  var i = 0
  while i < text.len:
    let c = text[i]
    if inDouble:
      if c == '\\' and i + 1 < text.len:
        i += 2
        continue
      if c == '"': inDouble = false
    elif inSingle:
      if c == '\'' and i + 1 < text.len and text[i + 1] == '\'':
        i += 2
        continue
      if c == '\'': inSingle = false
    else:
      if c == '"': inDouble = true
      elif c == '\'': inSingle = true
      elif c == ':':
        if i + 1 == text.len or text[i + 1] in {' ', '\t'}:
          return i
    inc i
  -1

proc isBlockScalarHeader(rest: string): bool =
  rest in ["|", "|-", "|+", ">", ">-", ">+"]

proc skipBlanks(lines: seq[YamlRawLine]; pos: var int) =
  while pos < lines.len and lines[pos].isBlank:
    inc pos

proc parseBlockScalar(lines: seq[YamlRawLine]; pos: var int; parentIndent: int;
                      header: string): SpecNode =
  let folded = header.startsWith(">")
  let stripTrailing = header.endsWith("-")
  let keepTrailing = header.endsWith("+")

  var blockLines: seq[string] = @[]
  var blockIndent = -1
  while pos < lines.len:
    let ln = lines[pos]
    if ln.isBlank:
      blockLines.add ""
      inc pos
      continue
    if ln.indent <= parentIndent:
      break
    if blockIndent < 0:
      blockIndent = ln.indent
    let sliceStart = min(blockIndent, ln.rawText.len)
    blockLines.add ln.rawText[sliceStart .. ^1]
    inc pos

  # Trim trailing empty lines according to chomping indicator.
  var trailingBlanks = 0
  while blockLines.len > 0 and blockLines[^1].len == 0:
    blockLines.setLen(blockLines.len - 1)
    inc trailingBlanks

  var text: string
  if not folded:
    text = blockLines.join("\n")
  else:
    var outParts: seq[string] = @[]
    var curPara: seq[string] = @[]
    for bl in blockLines:
      if bl.len == 0:
        if curPara.len > 0:
          outParts.add curPara.join(" ")
          curPara = @[]
        outParts.add ""
      else:
        curPara.add bl
    if curPara.len > 0:
      outParts.add curPara.join(" ")
    text = outParts.join("\n")

  if keepTrailing and trailingBlanks > 0:
    text.add "\n".repeat(trailingBlanks)
  elif not stripTrailing and text.len > 0:
    discard # clip mode: clean string without redundant trailing newline noise for docs
  newStringNode(text)

proc parseNode(lines: var seq[YamlRawLine]; pos: var int; indent: int): SpecNode

proc parseMap(lines: var seq[YamlRawLine]; pos: var int; indent: int): SpecNode =
  result = SpecNode(kind: snkMap)
  while true:
    skipBlanks(lines, pos)
    if pos >= lines.len or lines[pos].indent != indent:
      break
    if lines[pos].text == "-" or lines[pos].text.startsWith("- "):
      break
    let text = lines[pos].text
    var key: string
    var rest: string
    let colon = findMappingColon(text)
    if colon >= 0:
      key = unquoteKey(text[0 ..< colon])
      rest = if colon + 1 < text.len: text[colon + 1 .. ^1].strip() else: ""
    else:
      key = unquoteKey(text)
      rest = ""
    inc pos
    if isBlockScalarHeader(rest):
      result.fields.add (key, parseBlockScalar(lines, pos, indent, rest))
    elif rest.len > 0:
      result.fields.add (key, parseScalarOrFlow(rest))
    else:
      var peek = pos
      skipBlanks(lines, peek)
      if peek < lines.len and lines[peek].indent > indent:
        pos = peek
        result.fields.add (key, parseNode(lines, pos, lines[pos].indent))
      else:
        result.fields.add (key, newNullNode())

proc parseSeq(lines: var seq[YamlRawLine]; pos: var int; indent: int): SpecNode =
  result = SpecNode(kind: snkSeq)
  while true:
    skipBlanks(lines, pos)
    if pos >= lines.len or lines[pos].indent != indent:
      break
    if not (lines[pos].text == "-" or lines[pos].text.startsWith("- ")):
      break
    let text = lines[pos].text
    var j = 1
    while j < text.len and text[j] == ' ': inc j
    let rest = if j < text.len: text[j .. ^1] else: ""
    if rest.len == 0:
      inc pos
      skipBlanks(lines, pos)
      if pos < lines.len and lines[pos].indent > indent:
        result.items.add parseNode(lines, pos, lines[pos].indent)
      else:
        result.items.add newNullNode()
    elif isBlockScalarHeader(rest):
      inc pos
      result.items.add parseBlockScalar(lines, pos, indent, rest)
    else:
      # Check if `rest` is a scalar/flow or starts a nested mapping/sequence.
      let colon = findMappingColon(rest)
      if colon >= 0 or rest == "-" or rest.startsWith("- "):
        let childIndent = indent + j
        lines[pos] = YamlRawLine(indent: childIndent, text: rest,
                                 rawText: " ".repeat(childIndent) & rest, isBlank: false)
        result.items.add parseNode(lines, pos, childIndent)
      else:
        inc pos
        result.items.add parseScalarOrFlow(rest)

proc parseNode(lines: var seq[YamlRawLine]; pos: var int; indent: int): SpecNode =
  skipBlanks(lines, pos)
  if pos >= lines.len: return newNullNode()
  if lines[pos].text == "-" or lines[pos].text.startsWith("- "):
    parseSeq(lines, pos, indent)
  else:
    parseMap(lines, pos, indent)

proc parseYamlSubset*(raw: string): SpecNode =
  var lines: seq[YamlRawLine] = @[]
  for rawLine in raw.splitLines():
    let cleanRaw = if rawLine.endsWith("\r"): rawLine[0 ..< ^1] else: rawLine
    let noComment = stripInlineComment(cleanRaw)
    let stripped = noComment.strip()
    if stripped == "---" or stripped == "...":
      continue
    if stripped.len == 0:
      lines.add YamlRawLine(indent: 0, text: "", rawText: cleanRaw, isBlank: true)
      continue
    var indent = 0
    while indent < noComment.len and noComment[indent] == ' ': inc indent
    lines.add YamlRawLine(indent: indent, text: stripped, rawText: cleanRaw, isBlank: false)

  var pos = 0
  skipBlanks(lines, pos)
  if pos >= lines.len:
    raise newException(ValueError, "empty YAML document")
  result = parseNode(lines, pos, lines[pos].indent)

proc detectJson*(raw, sourcePath: string): bool =
  let lower = sourcePath.toLowerAscii()
  if lower.endsWith(".json"): return true
  if lower.endsWith(".yaml") or lower.endsWith(".yml"): return false
  let t = raw.strip()
  t.len > 0 and (t[0] == '{' or t[0] == '[')

proc parseSpecDocument*(raw: string; sourcePath: string = ""): SpecNode =
  if detectJson(raw, sourcePath):
    jsonToSpecNode(parseJson(raw))
  else:
    parseYamlSubset(raw)
