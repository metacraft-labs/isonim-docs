## isonim-docs Layer 3 — Multi-Language Unified Symbol IR (`symbol_ir.nim`).
##
## Lowers Nim, Rust, TypeScript, Python, and C/C++ declarations onto one
## canonical `SymbolModule` IR with hyperlinked `seq[SignatureToken]`,
## parameter/return/raises breakdowns, stability/visibility chips, bounded
## inline source snippets, trait/protocol impl groups, and bi-directional
## "Mentioned In" backlinks.
##
## Pure, dual-target (`nim c` & `nim js`), zero DOM/CSS/OS imports.

import std/[strutils, tables, sets]
import isonim/content/anchors
import ./nimdoc
import ./url_safety

type
  SymbolLang* = enum
    slNim
    slRust
    slTypeScript
    slPython
    slCpp

  SymbolKind* = enum
    skModule
    skType
    skStruct
    skClass
    skEnum
    skTrait        ## Rust trait / Swift protocol / TS interface / Nim concept
    skTypeAlias
    skFunction     ## Nim proc/func, Rust fn, TS/Py/C++ function
    skMethod
    skConstructor
    skMacro
    skTemplate
    skIterator
    skConverter
    skConstant
    skProperty
    skField
    skError

  SymbolVisibility* = enum
    svPublic
    svProtected
    svInternal
    svPrivate

  SymbolBadgeKind* = enum
    sbDeprecated
    sbExperimental
    sbUnsafe
    sbAsync
    sbConst        ## const / comptime / constexpr
    sbPure         ## noSideEffect / pure
    sbReadOnly

  SignatureTokenKind* = enum
    stkKeyword
    stkIdent
    stkTypeRef     ## hyperlinkable type or trait reference
    stkGenericParam
    stkPunctuation
    stkOperator
    stkLiteral
    stkLifetime
    stkAttribute   ## pragmas, decorators, #[attr]
    stkWhitespace

  SignatureToken* = object
    kind*: SignatureTokenKind
    text*: string
    targetQuery*: string  ## unresolved symbol name (e.g. "Vec2")
    resolvedHref*: string ## internal #sym-..., cross-page, or validated external URL

  SymbolParamDoc* = object
    name*: string
    typeTokens*: seq[SignatureToken]
    defaultVal*: string
    description*: string

  SymbolSourceSnippet* = object
    filePath*: string     ## repo-relative display path (never host-absolute!)
    startLine*: int
    endLine*: int
    code*: string         ## bounded source slice for inline toggle
    repoUrl*: string      ## optional external permalink (validated against http:/https: allowlist)

  SymbolMention* = object
    pageTitle*: string
    routePath*: string    ## canonical page URL (ending in `/`)
    sectionTitle*: string ## nearest enclosing H2/H3 heading, or "" if top-level

  TraitImplGroup* = object
    traitName*: string
    traitHref*: string
    forType*: string
    generics*: string
    methods*: seq[string] ## anchorIds of implementing methods

  SymbolItem* = object
    anchorId*: string
    name*: string
    displayName*: string
    qualifiedName*: string
    overloadSummary*: string ## concise parameter-type summary shown on overload pills
    kind*: SymbolKind
    kindLabel*: string    ## language-native label ("proc", "fn", "interface", "def")
    lang*: SymbolLang
    visibility*: SymbolVisibility
    badges*: seq[SymbolBadgeKind]
    deprecatedSince*: string
    deprecatedReplacement*: string
    signature*: string    ## plain-text fallback signature
    signatureTokens*: seq[SignatureToken]
    generics*: string
    params*: seq[SymbolParamDoc]
    returnTokens*: seq[SignatureToken]
    returnDoc*: string
    raisesOrErrors*: seq[string]
    pragmasOrAttrs*: seq[string]
    docstringMd*: string  ## rendered through extended-markdown-engine (URL-sanitized)
    ownerType*: string    ## grouping type name or ""
    traitName*: string    ## non-empty when inside a trait/protocol impl block
    source*: SymbolSourceSnippet
    mentionedIn*: seq[SymbolMention]

  SymbolModule* = object
    name*: string
    lang*: SymbolLang
    version*: string
    moduleDocMd*: string
    symbols*: seq[SymbolItem]
    traitImpls*: seq[TraitImplGroup]

  SymbolIngest* = object
    ok*: bool
    module*: SymbolModule
    errors*: seq[string]

  ExternalDocRoot* = object
    prefix*: string       ## e.g. "std::option::Option" or "std::"
    url*: string          ## validated http:/https: URL or base URL

proc langLabel*(lang: SymbolLang): string =
  case lang
  of slNim: "Nim"
  of slRust: "Rust"
  of slTypeScript: "TypeScript"
  of slPython: "Python"
  of slCpp: "C++"

proc langFence*(lang: SymbolLang): string =
  case lang
  of slNim: "nim"
  of slRust: "rust"
  of slTypeScript: "typescript"
  of slPython: "python"
  of slCpp: "cpp"

proc badgeLabel*(b: SymbolBadgeKind): string =
  case b
  of sbDeprecated: "DEPRECATED"
  of sbExperimental: "EXPERIMENTAL"
  of sbUnsafe: "UNSAFE"
  of sbAsync: "ASYNC"
  of sbConst: "CONST"
  of sbPure: "PURE"
  of sbReadOnly: "READ-ONLY"

proc badgeCssClass*(b: SymbolBadgeKind): string =
  case b
  of sbDeprecated: "docs-badge-deprecated"
  of sbExperimental, sbUnsafe: "docs-badge-experimental"
  of sbAsync: "docs-badge-dir-s2c"
  of sbConst, sbPure, sbReadOnly: "docs-badge-optional"

proc keywordsFor(lang: SymbolLang): HashSet[string] =
  case lang
  of slNim:
    toHashSet(["proc", "func", "method", "template", "macro", "iterator",
      "converter", "type", "object", "enum", "distinct", "ref", "ptr",
      "var", "let", "const", "lent", "sink", "tuple", "concept", "of", "not", "nil"])
  of slRust:
    toHashSet(["pub", "fn", "struct", "enum", "trait", "impl", "type", "const",
      "static", "async", "unsafe", "extern", "where", "for", "mut", "ref", "dyn", "in", "Self"])
  of slTypeScript:
    toHashSet(["export", "declare", "function", "class", "interface", "type",
      "enum", "const", "readonly", "async", "extends", "implements", "new",
      "public", "protected", "private", "abstract", "static", "keyof", "typeof"])
  of slPython:
    toHashSet(["def", "async", "class", "None", "True", "False", "return", "yield"])
  of slCpp:
    toHashSet(["namespace", "struct", "class", "enum", "template", "typename",
      "using", "const", "constexpr", "noexcept", "virtual", "override", "static",
      "inline", "explicit", "public", "protected", "private", "auto", "void"])

proc tokenizeSignature*(sig: string; lang: SymbolLang;
                        genericNames: HashSet[string] = initHashSet[string]()): seq[SignatureToken] =
  ## Lexes a declaration signature into typed `SignatureToken`s without raw HTML.
  let kws = keywordsFor(lang)
  var i = 0
  while i < sig.len:
    let c = sig[i]
    if c in {' ', '\t', '\n', '\r'}:
      var j = i
      while j < sig.len and sig[j] in {' ', '\t', '\n', '\r'}: inc j
      result.add SignatureToken(kind: stkWhitespace, text: sig[i ..< j])
      i = j
    elif c == '{' and i + 1 < sig.len and sig[i + 1] == '.':
      # Nim pragma `{. ... .}`
      let closeIdx = sig.find(".}", i + 2)
      let stop = if closeIdx >= 0: closeIdx + 2 else: sig.len
      result.add SignatureToken(kind: stkAttribute, text: sig[i ..< stop])
      i = stop
    elif c == '#' and i + 1 < sig.len and sig[i + 1] == '[':
      # Rust attribute `#[...]`
      let closeIdx = sig.find(']', i + 2)
      let stop = if closeIdx >= 0: closeIdx + 1 else: sig.len
      result.add SignatureToken(kind: stkAttribute, text: sig[i ..< stop])
      i = stop
    elif c == '\'' and lang == slRust and i + 1 < sig.len and sig[i + 1] in {'a'..'z', 'A'..'Z', '_'}:
      var j = i + 1
      while j < sig.len and sig[j] in IdentChars: inc j
      result.add SignatureToken(kind: stkLifetime, text: sig[i ..< j])
      i = j
    elif c == '"' or c == '\'':
      let q = c
      var j = i + 1
      while j < sig.len and sig[j] != q:
        if sig[j] == '\\' and j + 1 < sig.len: j += 2
        else: inc j
      if j < sig.len: inc j
      result.add SignatureToken(kind: stkLiteral, text: sig[i ..< j])
      i = j
    elif c in {'0'..'9'}:
      var j = i
      while j < sig.len and sig[j] in {'0'..'9', '.', '_', 'x', 'X', 'a'..'f', 'A'..'F'}: inc j
      result.add SignatureToken(kind: stkLiteral, text: sig[i ..< j])
      i = j
    elif c in {'a'..'z', 'A'..'Z', '_'}:
      var j = i
      while j < sig.len and sig[j] in IdentChars: inc j
      let word = sig[i ..< j]
      if word in kws:
        result.add SignatureToken(kind: stkKeyword, text: word)
      elif word in genericNames:
        result.add SignatureToken(kind: stkGenericParam, text: word)
      elif word.len > 0 and word[0] in {'A'..'Z'}:
        result.add SignatureToken(kind: stkTypeRef, text: word, targetQuery: word)
      else:
        result.add SignatureToken(kind: stkIdent, text: word)
      i = j
    elif c in {'(', ')', '[', ']', '{', '}', ',', ';', ':'}:
      if c == ':' and i + 1 < sig.len and sig[i + 1] == ':':
        result.add SignatureToken(kind: stkPunctuation, text: "::")
        i += 2
      else:
        result.add SignatureToken(kind: stkPunctuation, text: $c)
        i += 1
    elif c in {'-', '=', '>', '<', '*', '&', '|', '!', '?', '.', '+', '/'}:
      if (c == '-' and i + 1 < sig.len and sig[i + 1] == '>') or
         (c == '=' and i + 1 < sig.len and sig[i + 1] == '>'):
        result.add SignatureToken(kind: stkOperator, text: sig[i .. i + 1])
        i += 2
      else:
        result.add SignatureToken(kind: stkOperator, text: $c)
        i += 1
    else:
      result.add SignatureToken(kind: stkPunctuation, text: $c)
      i += 1

proc resolveTokens(tokens: var seq[SignatureToken];
                   localAnchors: Table[string, string];
                   siteIndex: Table[string, string];
                   externalRoots: seq[ExternalDocRoot]) =
  for i in 0 ..< tokens.len:
    if tokens[i].kind != stkTypeRef: continue
    let q = if tokens[i].targetQuery.len > 0: tokens[i].targetQuery else: tokens[i].text
    if localAnchors.hasKey(q):
      tokens[i].resolvedHref = "#" & localAnchors[q]
    elif siteIndex.hasKey(q):
      tokens[i].resolvedHref = safeDocUrl(siteIndex[q])
    else:
      for root in externalRoots:
        if q == root.prefix or (root.prefix.len > 0 and q.startsWith(root.prefix)):
          let safe = safeDocUrl(root.url)
          if safe.len > 0:
            tokens[i].resolvedHref = safe
            break

proc resolveSignatureLinks*(module: var SymbolModule;
                            siteIndex: Table[string, string] = initTable[string, string]();
                            externalRoots: seq[ExternalDocRoot] = @[]) =
  ## Populates `SignatureToken.resolvedHref` across every symbol's signature,
  ## parameter types, return type, and trait impls, enforcing `safeDocUrl`.
  var localAnchors = initTable[string, string]()
  for sym in module.symbols:
    if sym.name.len > 0 and not localAnchors.hasKey(sym.name):
      localAnchors[sym.name] = sym.anchorId
    if sym.displayName.len > 0 and not localAnchors.hasKey(sym.displayName):
      localAnchors[sym.displayName] = sym.anchorId

  for i in 0 ..< module.symbols.len:
    resolveTokens(module.symbols[i].signatureTokens, localAnchors, siteIndex, externalRoots)
    resolveTokens(module.symbols[i].returnTokens, localAnchors, siteIndex, externalRoots)
    for j in 0 ..< module.symbols[i].params.len:
      resolveTokens(module.symbols[i].params[j].typeTokens, localAnchors, siteIndex, externalRoots)
    if module.symbols[i].source.repoUrl.len > 0:
      module.symbols[i].source.repoUrl = safeDocUrl(module.symbols[i].source.repoUrl)

  for i in 0 ..< module.traitImpls.len:
    let tName = module.traitImpls[i].traitName
    if localAnchors.hasKey(tName):
      module.traitImpls[i].traitHref = "#" & localAnchors[tName]
    elif siteIndex.hasKey(tName):
      module.traitImpls[i].traitHref = safeDocUrl(siteIndex[tName])

# --- Nim -> SymbolModule lowering -----------------------------------------

proc parseNimParamDocs(sig: string; generics: HashSet[string]): seq[SymbolParamDoc] =
  let openP = sig.find('(')
  if openP < 0: return @[]
  var depth = 0
  var closeP = -1
  for i in openP ..< sig.len:
    if sig[i] == '(': inc depth
    elif sig[i] == ')':
      dec depth
      if depth == 0:
        closeP = i
        break
  if closeP <= openP + 1: return @[]
  let inner = sig[openP + 1 ..< closeP].strip()
  if inner.len == 0: return @[]

  # Split on top-level ';'
  var groups: seq[string] = @[]
  var cur = ""
  depth = 0
  for c in inner:
    case c
    of '(', '[', '{': inc depth; cur.add c
    of ')', ']', '}': dec depth; cur.add c
    of ';':
      if depth == 0:
        groups.add cur.strip()
        cur = ""
      else: cur.add c
    else: cur.add c
  if cur.strip().len > 0: groups.add cur.strip()

  for g in groups:
    let colon = g.find(':')
    if colon < 0: continue
    let namesPart = g[0 ..< colon].strip()
    var rest = g[colon + 1 .. ^1].strip()
    var defVal = ""
    let eq = rest.find('=')
    if eq >= 0:
      defVal = rest[eq + 1 .. ^1].strip()
      rest = rest[0 ..< eq].strip()
    let toks = tokenizeSignature(rest, slNim, generics)
    for rawN in namesPart.split(','):
      let nm = rawN.strip()
      if nm.len > 0:
        result.add SymbolParamDoc(name: nm, typeTokens: toks, defaultVal: defVal)

proc extractGenericIdents(generics: string): HashSet[string] =
  result = initHashSet[string]()
  if generics.len < 2: return
  let inner = generics.strip(chars = {'[', ']', '<', '>'})
  for part in inner.split({',', ';'}):
    let colon = part.find(':')
    let nm = (if colon >= 0: part[0 ..< colon] else: part).strip()
    if nm.len > 0: result.incl nm

proc findSourceSlice(lines: seq[string]; symName: string; kindLabel: string): tuple[startLine, endLine: int, code: string] =
  if lines.len == 0 or symName.len == 0: return (0, 0, "")
  for idx, line in lines:
    let stripped = line.strip()
    let matchesRoutine = kindLabel != "type" and stripped.startsWith(kindLabel & " ") and
      (symName & "*" in stripped or "`" & symName & "`*" in stripped)
    let matchesType = kindLabel == "type" and (symName & "*" in stripped) and "=" in stripped
    if matchesRoutine or matchesType:
      let baseIndent = line.len - line.strip(leading = true, trailing = false).len
      var endIdx = idx
      var k = idx + 1
      while k < lines.len and k - idx < 24:
        let l = lines[k]
        if l.strip().len == 0:
          inc k
          continue
        let ind = l.len - l.strip(leading = true, trailing = false).len
        if ind <= baseIndent: break
        endIdx = k
        inc k
      return (idx + 1, endIdx + 1, lines[idx .. endIdx].join("\n"))
  (0, 0, "")

proc nimKindToSymbolKind(k: NimSymbolKind; hasOwner: bool): SymbolKind =
  case k
  of nskType: skType
  of nskProc, nskFunc: (if hasOwner: skMethod else: skFunction)
  of nskTemplate: skTemplate
  of nskMacro: skMacro
  of nskIterator: skIterator
  of nskConverter: skConverter
  of nskMethod: skMethod

proc nimKindLabel(k: NimSymbolKind): string =
  case k
  of nskType: "type"
  of nskProc: "proc"
  of nskFunc: "func"
  of nskTemplate: "template"
  of nskMacro: "macro"
  of nskIterator: "iterator"
  of nskConverter: "converter"
  of nskMethod: "method"

proc nimModuleToSymbolModule*(m: NimModule; rawSource: string = "";
                              filePath: string = "";
                              repoBaseUrl: string = ""): SymbolModule =
  result = SymbolModule(name: m.name, lang: slNim, moduleDocMd: m.moduleDoc)
  let lines = if rawSource.len > 0: rawSource.splitLines() else: @[]
  var reg = newAnchorIdRegistry()

  for s in m.symbols:
    let disp = if s.ownerType.len > 0: s.ownerType & "." & s.name else: s.name
    let anchor = reg.nextRawId("sym-" & disp)
    let kLbl = nimKindLabel(s.kind)
    let genSet = extractGenericIdents(s.generics)
    let params = parseNimParamDocs(s.signature, genSet)
    let retToks = if s.returnType.len > 0: tokenizeSignature(s.returnType, slNim, genSet) else: @[]

    var paramSummaryParts: seq[string] = @[]
    for p in params:
      var ts = ""
      for t in p.typeTokens: ts.add t.text
      paramSummaryParts.add ts.strip()
    let ovSummary = "(" & paramSummaryParts.join(", ") & ")" &
      (if s.returnType.len > 0: " -> " & s.returnType else: "")

    var badges: seq[SymbolBadgeKind] = @[]
    var raisesList: seq[string] = @[]
    if s.kind == nskFunc: badges.add sbPure
    for p in s.pragmas:
      let low = p.toLowerAscii()
      if "deprecated" in low and sbDeprecated notin badges: badges.add sbDeprecated
      if "nosideeffect" in low and sbPure notin badges: badges.add sbPure
      if "async" in low and sbAsync notin badges: badges.add sbAsync
      if "raises" in low: raisesList.add p

    let (sl, el, sliceCode) = findSourceSlice(lines, s.name, kLbl)
    var rUrl = ""
    if repoBaseUrl.len > 0 and filePath.len > 0 and sl > 0:
      rUrl = safeDocUrl(repoBaseUrl.strip(trailing = true, chars = {'/'}) & "/" & filePath & "#L" & $sl)

    result.symbols.add SymbolItem(
      anchorId: anchor,
      name: s.name,
      displayName: disp,
      qualifiedName: (if m.name.len > 0: m.name & "." & disp else: disp),
      overloadSummary: ovSummary,
      kind: nimKindToSymbolKind(s.kind, s.ownerType.len > 0),
      kindLabel: kLbl,
      lang: slNim,
      visibility: svPublic,
      badges: badges,
      signature: s.signature,
      signatureTokens: tokenizeSignature(s.signature, slNim, genSet),
      generics: s.generics,
      params: params,
      returnTokens: retToks,
      raisesOrErrors: raisesList,
      pragmasOrAttrs: s.pragmas,
      docstringMd: s.docstring,
      ownerType: s.ownerType,
      source: SymbolSourceSnippet(filePath: filePath, startLine: sl, endLine: el,
        code: sliceCode, repoUrl: rUrl))

  resolveSignatureLinks(result)
