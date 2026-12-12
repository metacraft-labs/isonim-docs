## isonim-docs Layer 3 — symbol reference ViewModel (M8 + SOTA multi-language upgrade).
##
## Preserves 100% backward compatibility with M8 `SymbolReferenceViewModel`,
## `buildSymbolReferenceViewModel`, `symbolDisplayName`, `symbolBaseId`,
## `symbolAnchorIds`, `addSymbolIndexEntries`, and `queryKeysFor`, while adding
## the reactive `SymbolReferenceVM` with IsoNim `Signal[T]`/`Memo[T]`,
## Rustdoc-style type-signature search (`scoreSymbolQuery`), overload grouping,
## trait/protocol impl blocks, inline source toggles, and bi-directional
## "Mentioned In" backlinks.
##
## Pure, dual-target (`nim c` & `nim js`), zero DOM/CSS/OS imports.

import std/[strutils, tables, sets, algorithm]
import isonim/core/[signals, computation]
export signals, computation
import isonim/content/anchors
import ./nimdoc
import ./symbol_ir
import ./routes

export symbol_ir

type
  # --- Backward-compatible M8 snapshot ViewModel types --------------------
  SymbolNavEntry* = object
    anchorId*: string
    displayName*: string
    kindLabel*: string

  SymbolEntryViewModel* = object
    anchorId*: string
    displayName*: string
    name*: string
    kindLabel*: string
    signature*: string
    generics*: string
    docstring*: string
    pragmas*: seq[string]
    ownerType*: string

  SymbolReferenceViewModel* = object
    title*: string
    moduleName*: string
    moduleDoc*: string
    navEntries*: seq[SymbolNavEntry]
    symbols*: seq[SymbolEntryViewModel]
    errors*: seq[string]

  # --- SOTA Multi-Language Reactive ViewModel types -----------------------
  SymbolOverloadCluster* = object
    clusterKey*: string      ## "Owner.name" or "name"
    displayName*: string
    kindLabel*: string
    primaryAnchorId*: string
    overloadCount*: int
    items*: seq[SymbolItem]

  SymbolNavGroup* = object
    title*: string           ## "Types", "Traits & Interfaces", "Functions", "Macros & Templates", "Constants"
    clusters*: seq[SymbolOverloadCluster]

  SymbolJumpMatch* = object
    anchorId*: string
    displayName*: string
    kindLabel*: string
    signature*: string
    score*: int

  SymbolReferenceVM* = ref object
    module*: SymbolModule
    fallbackTitle*: string
    errors*: seq[string]
    # 10 reactive state signals per library-api-reference.org
    searchQuery*: Signal[string]
    kindFilter*: Signal[set[SymbolKind]]
    showInternal*: Signal[bool]
    showDeprecated*: Signal[bool]
    activeSymbolAnchor*: Signal[string]
    jumpOpen*: Signal[bool]
    jumpCursor*: Signal[int]
    expandedSourceIds*: Signal[HashSet[string]]
    expandedTraitImpls*: Signal[HashSet[string]]
    expandedOverloads*: Signal[HashSet[string]]
    # Derived memos
    navGroups*: Memo[seq[SymbolNavGroup]]
    visibleSymbols*: Memo[seq[SymbolItem]]
    jumpResults*: Memo[seq[SymbolJumpMatch]]

# --- M8 legacy procs (100% preserved) -------------------------------------

proc kindLabel*(kind: NimSymbolKind): string =
  case kind
  of nskType: "type"
  of nskProc: "proc"
  of nskFunc: "func"
  of nskTemplate: "template"
  of nskMacro: "macro"
  of nskIterator: "iterator"
  of nskConverter: "converter"
  of nskMethod: "method"

proc symbolDisplayName*(sym: NimSymbol): string =
  if sym.ownerType.len > 0: sym.ownerType & "." & sym.name else: sym.name

proc symbolBaseId*(sym: NimSymbol): string =
  "sym-" & symbolDisplayName(sym)

proc symbolAnchorIds*(module: NimModule): seq[string] =
  var reg = newAnchorIdRegistry()
  for sym in module.symbols:
    result.add reg.nextRawId(symbolBaseId(sym))

proc symbolAnchorIds*(module: SymbolModule): seq[string] =
  for sym in module.symbols:
    result.add sym.anchorId

proc queryKeysFor*(sym: NimSymbol; moduleName: string): seq[string] =
  let disp = symbolDisplayName(sym)
  result.add disp
  if moduleName.len > 0:
    result.add moduleName & "." & disp

proc addSymbolIndexEntries*(index: var Table[string, string]; module: NimModule;
                            routePath: string) =
  var reg = newAnchorIdRegistry()
  for sym in module.symbols:
    let anchor = reg.nextRawId(symbolBaseId(sym))
    let href = routeUrl(routePath & "#" & anchor)
    for key in queryKeysFor(sym, module.name):
      if not index.hasKey(key): index[key] = href

proc addSymbolIndexEntries*(index: var Table[string, string]; module: SymbolModule;
                            routePath: string) =
  for sym in module.symbols:
    let href = routeUrl(routePath & "#" & sym.anchorId)
    if sym.displayName.len > 0 and not index.hasKey(sym.displayName):
      index[sym.displayName] = href
    if sym.qualifiedName.len > 0 and not index.hasKey(sym.qualifiedName):
      index[sym.qualifiedName] = href

proc buildSymbolReferenceViewModel*(ingest: NimDocIngest; fallbackTitle: string = ""):
    SymbolReferenceViewModel =
  let module = ingest.module
  result.moduleName = module.name
  result.moduleDoc = module.moduleDoc
  result.errors = ingest.errors
  result.title =
    if module.name.len > 0: module.name
    else: fallbackTitle

  var reg = newAnchorIdRegistry()
  for sym in module.symbols:
    let anchorId = reg.nextRawId(symbolBaseId(sym))
    let disp = symbolDisplayName(sym)
    result.symbols.add SymbolEntryViewModel(
      anchorId: anchorId,
      displayName: disp,
      name: sym.name,
      kindLabel: kindLabel(sym.kind),
      signature: sym.signature,
      generics: sym.generics,
      docstring: sym.docstring,
      pragmas: sym.pragmas,
      ownerType: sym.ownerType)
    result.navEntries.add SymbolNavEntry(
      anchorId: anchorId, displayName: disp, kindLabel: kindLabel(sym.kind))

# --- Type-Signature & Kind-Prefix Search Scorer ---------------------------

proc kindPrefixMatches(prefix: string; sym: SymbolItem): bool =
  case prefix.toLowerAscii()
  of "type", "struct", "class", "enum", "alias":
    sym.kind in {skType, skStruct, skClass, skEnum, skTypeAlias}
  of "trait", "interface", "protocol", "concept":
    sym.kind == skTrait
  of "fn", "func", "proc", "function", "def":
    sym.kind in {skFunction, skMethod, skConstructor}
  of "method":
    sym.kind == skMethod
  of "macro", "template":
    sym.kind in {skMacro, skTemplate}
  of "iter", "iterator":
    sym.kind == skIterator
  of "const", "constant", "prop", "property":
    sym.kind in {skConstant, skProperty, skField}
  else:
    sym.kindLabel.toLowerAscii() == prefix.toLowerAscii()

proc collectParamTypeTexts(sym: SymbolItem): seq[string] =
  for p in sym.params:
    for t in p.typeTokens:
      if t.kind in {stkTypeRef, stkIdent, stkGenericParam}:
        result.add t.text.toLowerAscii()

proc collectReturnTypeTexts(sym: SymbolItem): seq[string] =
  for t in sym.returnTokens:
    if t.kind in {stkTypeRef, stkIdent, stkGenericParam}:
      result.add t.text.toLowerAscii()

proc scoreSymbolQuery*(sym: SymbolItem; rawQuery: string): int =
  ## Deterministic pure scorer supporting:
  ##  - Kind prefix: `fn:parse`, `type:Vec`, `trait:Render`, `proc:len`
  ##  - Arrow type signature: `Vec2 -> float`, `-> Result`
  ##  - Plain text: exact name (100) > prefix (75) > substring (50) > param/sig (30) > docstring (15)
  ## Returns 0 if no match.
  let q = rawQuery.strip()
  if q.len == 0: return 1

  # 1. Arrow type-signature query (`<inTypes> -> <outType>`)
  let arrowIdx = q.find("->")
  if arrowIdx >= 0:
    let inPart = q[0 ..< arrowIdx].strip().toLowerAscii()
    let outPart = q[arrowIdx + 2 .. ^1].strip().toLowerAscii()
    let paramTypes = collectParamTypeTexts(sym)
    let retTypes = collectReturnTypeTexts(sym)
    if inPart.len > 0:
      for tok in inPart.split({',', ' '}):
        let clean = tok.strip()
        if clean.len == 0: continue
        var found = false
        for pt in paramTypes:
          if clean in pt: found = true; break
        if not found: return 0
    if outPart.len > 0:
      var foundRet = false
      for rt in retTypes:
        if outPart in rt: foundRet = true; break
      if not foundRet: return 0
    return 90

  # 2. Kind prefix (`fn:parse`, `type:Vec`, `proc:len`)
  var term = q
  let colonIdx = q.find(':')
  if colonIdx > 0 and (colonIdx + 1 >= q.len or q[colonIdx + 1] != ':'):
    let prefix = q[0 ..< colonIdx].strip()
    if not kindPrefixMatches(prefix, sym):
      return 0
    term = q[colonIdx + 1 .. ^1].strip()
    if term.len == 0:
      return 60

  let low = term.toLowerAscii()
  let nameLow = sym.name.toLowerAscii()
  let dispLow = sym.displayName.toLowerAscii()
  let qualLow = sym.qualifiedName.toLowerAscii()
  if nameLow == low or dispLow == low: return 100
  if nameLow.startsWith(low) or dispLow.startsWith(low): return 75
  if low in nameLow or low in dispLow or low in qualLow: return 50
  for p in sym.params:
    if low in p.name.toLowerAscii(): return 35
  if low in sym.signature.toLowerAscii(): return 30
  if low in sym.docstringMd.toLowerAscii(): return 15
  0

# --- Reactive SymbolReferenceVM Constructor & Reducers --------------------

proc navGroupTitleFor(k: SymbolKind): string =
  case k
  of skType, skStruct, skClass, skEnum, skTypeAlias, skError: "Types"
  of skTrait: "Traits & Interfaces"
  of skFunction, skMethod, skConstructor, skIterator, skConverter: "Functions & Methods"
  of skMacro, skTemplate: "Macros & Templates"
  of skConstant, skProperty, skField, skModule: "Constants & Fields"

proc isVisibleUnderFilters(sym: SymbolItem; kindFilter: set[SymbolKind];
                           showInternal, showDeprecated: bool): bool =
  if sym.visibility == svPrivate: return false
  if sym.visibility in {svInternal, svProtected} and not showInternal: return false
  if (sbDeprecated in sym.badges) and not showDeprecated: return false
  if kindFilter.card > 0 and sym.kind notin kindFilter: return false
  true

proc newSymbolReferenceVM*(ingest: SymbolIngest; fallbackTitle: string = "";
                           mentions: Table[string, seq[SymbolMention]] = initTable[string, seq[SymbolMention]]();
                           routePath: string = ""): SymbolReferenceVM =
  var modCopy = ingest.module
  if mentions.len > 0:
    for i in 0 ..< modCopy.symbols.len:
      let key1 = routePath & "#" & modCopy.symbols[i].anchorId
      let key2 = routeUrl(routePath & "#" & modCopy.symbols[i].anchorId)
      if mentions.hasKey(key1):
        modCopy.symbols[i].mentionedIn = mentions[key1]
      elif mentions.hasKey(key2):
        modCopy.symbols[i].mentionedIn = mentions[key2]

  result = SymbolReferenceVM(
    module: modCopy,
    fallbackTitle: fallbackTitle,
    errors: ingest.errors,
    searchQuery: createSignal(""),
    kindFilter: createSignal(set[SymbolKind]({})),
    showInternal: createSignal(false),
    showDeprecated: createSignal(true),
    activeSymbolAnchor: createSignal(if modCopy.symbols.len > 0: modCopy.symbols[0].anchorId else: ""),
    jumpOpen: createSignal(false),
    jumpCursor: createSignal(-1),
    expandedSourceIds: createSignal(initHashSet[string]()),
    expandedTraitImpls: createSignal(initHashSet[string]()),
    expandedOverloads: createSignal(initHashSet[string]()))

  let vm = result
  result.visibleSymbols = createMemo(proc(): seq[SymbolItem] =
    let q = vm.searchQuery.val.strip()
    let kf = vm.kindFilter.val
    let showInt = vm.showInternal.val
    let showDep = vm.showDeprecated.val
    for sym in vm.module.symbols:
      if not isVisibleUnderFilters(sym, kf, showInt, showDep): continue
      if q.len > 0 and scoreSymbolQuery(sym, q) == 0: continue
      result.add sym
  )

  result.navGroups = createMemo(proc(): seq[SymbolNavGroup] =
    let syms = vm.visibleSymbols.val
    let groupOrder = ["Types", "Traits & Interfaces", "Functions & Methods",
                      "Macros & Templates", "Constants & Fields"]
    var buckets = initTable[string, seq[SymbolOverloadCluster]]()
    var clusterIdxByKey = initTable[string, tuple[grp: string, idx: int]]()
    for g in groupOrder: buckets[g] = @[]

    for sym in syms:
      let grp = navGroupTitleFor(sym.kind)
      let cKey = grp & "::" & sym.displayName
      if clusterIdxByKey.hasKey(cKey):
        let loc = clusterIdxByKey[cKey]
        buckets[loc.grp][loc.idx].items.add sym
        inc buckets[loc.grp][loc.idx].overloadCount
      else:
        clusterIdxByKey[cKey] = (grp, buckets[grp].len)
        buckets[grp].add SymbolOverloadCluster(
          clusterKey: sym.displayName,
          displayName: sym.displayName,
          kindLabel: sym.kindLabel,
          primaryAnchorId: sym.anchorId,
          overloadCount: 1,
          items: @[sym])

    for g in groupOrder:
      if buckets[g].len > 0:
        result.add SymbolNavGroup(title: g, clusters: buckets[g])
  )

  result.jumpResults = createMemo(proc(): seq[SymbolJumpMatch] =
    let q = vm.searchQuery.val.strip()
    let showInt = vm.showInternal.val
    let showDep = vm.showDeprecated.val
    for sym in vm.module.symbols:
      if not isVisibleUnderFilters(sym, {}, showInt, showDep): continue
      let sc = scoreSymbolQuery(sym, q)
      if sc > 0:
        result.add SymbolJumpMatch(
          anchorId: sym.anchorId,
          displayName: sym.displayName,
          kindLabel: sym.kindLabel,
          signature: sym.signature,
          score: sc)
    result.sort(proc(a, b: SymbolJumpMatch): int =
      let c = cmp(b.score, a.score)
      if c != 0: c else: cmp(a.displayName, b.displayName))
  )

proc title*(vm: SymbolReferenceVM): string =
  if vm.module.name.len > 0: vm.module.name else: vm.fallbackTitle

proc toggleKindFilter*(vm: SymbolReferenceVM; kind: SymbolKind) =
  var s = vm.kindFilter.val
  if kind in s: s.excl kind else: s.incl kind
  vm.kindFilter.val = s

proc toggleSourceExpanded*(vm: SymbolReferenceVM; anchorId: string) =
  var s = vm.expandedSourceIds.val
  if anchorId in s: s.excl anchorId else: s.incl anchorId
  vm.expandedSourceIds.val = s

proc toggleTraitImplExpanded*(vm: SymbolReferenceVM; key: string) =
  var s = vm.expandedTraitImpls.val
  if key in s: s.excl key else: s.incl key
  vm.expandedTraitImpls.val = s

proc toggleOverloadsExpanded*(vm: SymbolReferenceVM; clusterKey: string) =
  var s = vm.expandedOverloads.val
  if clusterKey in s: s.excl clusterKey else: s.incl clusterKey
  vm.expandedOverloads.val = s
