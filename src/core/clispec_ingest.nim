## isonim-docs Layer 3 — CLI reference schema ingestion (`clispec_ingest.nim`).
##
## Pure, filesystem-free, dual-target (`nim c` & `nim js`, std/[json, strutils, sets]
## only). Lowers `clispec-help/1` (nim-cli-spec `--help=json`), Rust `clap` JSON
## (`clap-json/1`), and portable `cli-ref/1` JSON onto one canonical
## `CliReferenceSpec` IR, with tolerant error reporting (never raises on
## malformed input) and optional `cli-ref-overlay/1` sidecar enrichment.

import std/[json, strutils, sets, tables]

type
  CliParamKind* = enum
    cpkPositional
    cpkFlag

  CliValueMode* = enum
    cvmNone       ## boolean switch or counted flag
    cvmRequired   ## requires a value (--out <path>)
    cvmOptional   ## bare flag takes optionalValue, or --flag=val

  CliArgFormat* = enum
    cafSeparate   ## --flag value or --flag=value
    cafEquals     ## --flag=value only
    cafConcat     ## -DVALUE

  CliVisibility* = enum
    cvShown
    cvInternal
    cvHidden

  CliTier* = enum
    ctPrimary
    ctSecondary

  CliStability* = enum
    csStable
    csExperimental
    csDeprecated

  CliParamSpec* = object
    name*: string
    kind*: CliParamKind
    spellings*: seq[string]          ## e.g. @["--format", "-f"]
    negation*: string                ## e.g. "--no-color", or ""
    valueMode*: CliValueMode
    format*: CliArgFormat
    valueName*: string               ## semantic type name
    placeholder*: string             ## display metavariable (<path>, <n>)
    choices*: seq[string]            ## closed enum values, empty if open
    isList*: bool
    separator*: string               ## list delimiter if any (e.g. ",")
    counted*: bool                   ## -v, -vv, -vvv
    required*: bool
    hasDefault*: bool                ## true even when defaultVal == "" (distinguishes JSON null)
    defaultVal*: string              ## default literal when hasDefault == true
    envVars*: seq[string]            ## ordered by precedence, first match wins
    configKeys*: seq[tuple[source: string, key: string]]
    group*: string                   ## parameter group heading
    visibility*: CliVisibility
    stability*: CliStability
    deprecatedMsg*: string
    position*: int                   ## positional index (0-based)
    rest*: bool                      ## captures all remaining argv verbatim
    afterSeparator*: bool            ## captures argv after `--`
    acceptsNextWord*: bool           ## for cvmOptional: bare flag may consume next word
    refuseFalse*: bool               ## boolean switch refuses explicit false (--flag=false)
    dynamicCompletion*: bool         ## dynamic shell completion registered
    completer*: string               ## completer expression name, or ""
    declaredIn*: seq[string]         ## command path that declared this param
    inherited*: bool                 ## true when declaredIn != current command path
    exclusiveGroup*: string          ## mutual-exclusion group ID, or ""
    conflictsWith*: seq[string]      ## parameter names that cannot co-occur
    requiresParams*: seq[string]     ## parameter names required when set
    implies*: seq[tuple[param: string, value: string]]
    alsoSets*: seq[tuple[param: string, value: string]]
    help*: string
    longHelp*: string

  CliRetiredSpec* = object
    spelling*: string
    kind*: string                    ## "flag" | "subcommand"
    replacement*: string
    declaredIn*: seq[string]

  CliExampleSpec* = object
    title*: string
    commandSh*: string               ## POSIX / Bash / Zsh invocation
    commandPwsh*: string             ## optional PowerShell variant (synthesized if empty)
    help*: string
    output*: string                  ## optional expected stdout/stderr snippet
    dryRunOutput*: string            ## optional dry-run comparison snippet

  CliExitCodeSpec* = object
    code*: int
    name*: string                    ## e.g. "OK", "RUNTIME_ERROR", "USAGE_ERROR"
    severity*: string                ## "success" | "error" | "warning" | "info"
    meaning*: string
    recovery*: string                ## actionable remediation hint

  CliCommandSpec* = object
    name*: string
    path*: seq[string]               ## e.g. @["trace", "export"]
    aliases*: seq[string]
    usage*: string
    help*: string
    longHelp*: string
    group*: string
    tier*: CliTier
    visibility*: CliVisibility
    stability*: CliStability
    shadowedByWord*: bool
    params*: seq[CliParamSpec]
    retired*: seq[CliRetiredSpec]
    examples*: seq[CliExampleSpec]
    exitCodes*: seq[CliExitCodeSpec] ## overrides/extends spec-level exit codes
    subcommands*: seq[CliCommandSpec]

  CliReferenceSpec* = object
    program*: string
    version*: string
    summary*: string
    conventions*: seq[tuple[source: string, style: string]]
    flagMatching*: string
    commandMatching*: string         ## "exact" | "ignoreCase" | "ignoreStyle"
    parseRules*: seq[string]
    defaultExitCodes*: seq[CliExitCodeSpec]
    root*: CliCommandSpec

  CliSpecIngest* = object
    ok*: bool
    spec*: CliReferenceSpec
    errors*: seq[string]

# --- JSON extraction helpers ----------------------------------------------

proc jStr(n: JsonNode; key: string; defaultVal = ""): string =
  if n == nil or n.kind != JObject or not n.hasKey(key): return defaultVal
  let v = n[key]
  case v.kind
  of JString: v.getStr()
  of JInt: $v.getInt()
  of JFloat: $v.getFloat()
  of JBool: (if v.getBool(): "true" else: "false")
  else: defaultVal

proc jBool(n: JsonNode; key: string; defaultVal = false): bool =
  if n == nil or n.kind != JObject or not n.hasKey(key): return defaultVal
  let v = n[key]
  case v.kind
  of JBool: v.getBool()
  of JString: v.getStr().toLowerAscii() == "true"
  else: defaultVal

proc jInt(n: JsonNode; key: string; defaultVal = 0): int =
  if n == nil or n.kind != JObject or not n.hasKey(key): return defaultVal
  let v = n[key]
  case v.kind
  of JInt: v.getInt()
  of JString:
    try: parseInt(v.getStr())
    except ValueError: defaultVal
  else: defaultVal

proc jStrSeq(n: JsonNode; key: string): seq[string] =
  if n == nil or n.kind != JObject or not n.hasKey(key): return @[]
  let v = n[key]
  if v.kind == JArray:
    for it in v.items:
      case it.kind
      of JString: result.add it.getStr()
      of JInt: result.add $it.getInt()
      of JFloat: result.add $it.getFloat()
      of JBool: result.add (if it.getBool(): "true" else: "false")
      else: discard
  elif v.kind == JString and v.getStr().len > 0:
    result.add v.getStr()

proc parseVisibility(s: string): CliVisibility =
  case s.toLowerAscii()
  of "internal": cvInternal
  of "hidden": cvHidden
  else: cvShown

proc parseTier(s: string): CliTier =
  case s.toLowerAscii()
  of "secondary", "advanced", "plumbing": ctSecondary
  else: ctPrimary

proc parseStability(s: string): CliStability =
  case s.toLowerAscii()
  of "experimental", "unstable", "beta", "alpha": csExperimental
  of "deprecated": csDeprecated
  else: csStable

proc parseArgFormat(s: string): CliArgFormat =
  case s.toLowerAscii()
  of "equals", "eq": cafEquals
  of "concat", "attached": cafConcat
  else: cafSeparate

proc parseValueMode(s: string): CliValueMode =
  case s.toLowerAscii()
  of "required", "value", "req": cvmRequired
  of "optional", "opt": cvmOptional
  else: cvmNone

proc parseExitCodes(arr: JsonNode): seq[CliExitCodeSpec] =
  if arr == nil or arr.kind != JArray: return @[]
  for it in arr.items:
    if it.kind != JObject: continue
    let code = jInt(it, "code", 0)
    let sev = jStr(it, "severity",
      if code == 0: "success"
      elif code == 2: "warning"
      else: "error")
    result.add CliExitCodeSpec(
      code: code,
      name: jStr(it, "name", if code == 0: "OK" else: "ERROR_" & $code),
      severity: sev,
      meaning: jStr(it, "meaning", jStr(it, "description")),
      recovery: jStr(it, "recovery", jStr(it, "remediation")))

proc parseExamples(arr: JsonNode): seq[CliExampleSpec] =
  if arr == nil or arr.kind != JArray: return @[]
  for it in arr.items:
    if it.kind == JString:
      result.add CliExampleSpec(commandSh: it.getStr())
    elif it.kind == JObject:
      let shCmd = jStr(it, "commandSh", jStr(it, "command", jStr(it, "sh")))
      let pwshCmd = jStr(it, "commandPwsh", jStr(it, "pwsh"))
      result.add CliExampleSpec(
        title: jStr(it, "title"),
        commandSh: shCmd,
        commandPwsh: pwshCmd,
        help: jStr(it, "help", jStr(it, "description")),
        output: jStr(it, "output", jStr(it, "liveOutput")),
        dryRunOutput: jStr(it, "dryRunOutput", jStr(it, "dry_run_output")))

proc parseRetired(arr: JsonNode): seq[CliRetiredSpec] =
  if arr == nil or arr.kind != JArray: return @[]
  for it in arr.items:
    if it.kind != JObject: continue
    result.add CliRetiredSpec(
      spelling: jStr(it, "spelling", jStr(it, "name")),
      kind: jStr(it, "kind", "flag"),
      replacement: jStr(it, "replacement"),
      declaredIn: jStrSeq(it, "declaredIn"))

proc parsePairEffects(node: JsonNode; key: string): seq[tuple[param: string, value: string]] =
  if node == nil or node.kind != JObject or not node.hasKey(key): return @[]
  let v = node[key]
  if v.kind == JArray:
    for it in v.items:
      if it.kind == JObject:
        result.add (jStr(it, "param", jStr(it, "name")), jStr(it, "value", "true"))
      elif it.kind == JString:
        let s = it.getStr()
        let eq = s.find('=')
        if eq >= 0:
          result.add (s[0 ..< eq].strip(), s[eq + 1 .. ^1].strip())
        else:
          result.add (s.strip(), "true")
  elif v.kind == JObject:
    for pk, pv in v.fields:
      let valStr = case pv.kind
        of JString: pv.getStr()
        of JBool: (if pv.getBool(): "true" else: "false")
        of JInt: $pv.getInt()
        of JFloat: $pv.getFloat()
        else: ""
      result.add (pk, valStr)

# --- 1. `clispec-help/1` & `cli-ref/1` ingestion -------------------------

proc parseClispecParam(p: JsonNode; cmdPath: seq[string]): CliParamSpec =
  let kindStr = jStr(p, "kind", "flag").toLowerAscii()
  let kind = if kindStr == "positional" or kindStr == "pos": cpkPositional else: cpkFlag
  result.name = jStr(p, "name")
  result.kind = kind
  result.spellings = jStrSeq(p, "spellings")
  if result.spellings.len == 0 and kind == cpkFlag and result.name.len > 0:
    result.spellings = @["--" & result.name]
  result.negation = jStr(p, "negation")

  # Value mode can be specified via `value` object/string or `valueMode`.
  if p.hasKey("value"):
    let valNode = p["value"]
    if valNode.kind == JString:
      result.valueMode = parseValueMode(valNode.getStr())
    elif valNode.kind == JObject:
      result.valueMode = parseValueMode(jStr(valNode, "mode", "required"))
      result.valueName = jStr(valNode, "type", jStr(valNode, "name"))
      result.placeholder = jStr(valNode, "placeholder", jStr(valNode, "metavar"))
      result.choices = jStrSeq(valNode, "choices")
    elif valNode.kind == JBool:
      result.valueMode = if valNode.getBool(): cvmRequired else: cvmNone
  if p.hasKey("valueMode"):
    result.valueMode = parseValueMode(jStr(p, "valueMode"))
  if kind == cpkPositional and result.valueMode == cvmNone:
    result.valueMode = cvmRequired

  result.format = parseArgFormat(jStr(p, "format", "separate"))
  if result.valueName.len == 0:
    result.valueName = jStr(p, "valueName", jStr(p, "valueType", jStr(p, "type")))
  if result.placeholder.len == 0:
    result.placeholder = jStr(p, "placeholder", jStr(p, "metavar"))
  if result.choices.len == 0:
    result.choices = jStrSeq(p, "choices")

  result.isList = jBool(p, "list", jBool(p, "isList", false))
  result.separator = jStr(p, "separator")
  result.counted = jBool(p, "counted", false)
  result.required = jBool(p, "required", false)

  # CRITICAL: distinguish JSON `null` (no default) from `""` (empty-string default)!
  if p.hasKey("default") and p["default"].kind != JNull:
    result.hasDefault = true
    let dv = p["default"]
    case dv.kind
    of JString: result.defaultVal = dv.getStr()
    of JBool: result.defaultVal = if dv.getBool(): "true" else: "false"
    of JInt: result.defaultVal = $dv.getInt()
    of JFloat: result.defaultVal = $dv.getFloat()
    of JArray:
      var items: seq[string] = @[]
      for it in dv.items:
        items.add(if it.kind == JString: it.getStr() else: $it)
      result.defaultVal = items.join(",")
    else: result.defaultVal = $dv

  result.envVars = jStrSeq(p, "env")
  if result.envVars.len == 0:
    result.envVars = jStrSeq(p, "envVars")

  if p.hasKey("configKeys"):
    let ck = p["configKeys"]
    if ck.kind == JArray:
      for it in ck.items:
        if it.kind == JObject:
          result.configKeys.add (jStr(it, "source", "config"), jStr(it, "key"))
        elif it.kind == JString:
          result.configKeys.add ("config", it.getStr())
    elif ck.kind == JObject:
      for src, kNode in ck.fields:
        result.configKeys.add (src, if kNode.kind == JString: kNode.getStr() else: $kNode)

  result.group = jStr(p, "group")
  result.visibility = parseVisibility(jStr(p, "visibility", "shown"))
  result.stability = parseStability(jStr(p, "stability", "stable"))
  result.deprecatedMsg = jStr(p, "deprecatedMsg", jStr(p, "deprecated"))
  if result.deprecatedMsg.len > 0 and result.stability == csStable:
    result.stability = csDeprecated
  result.position = jInt(p, "position", 0)
  result.rest = jBool(p, "rest", false)
  result.afterSeparator = jBool(p, "afterSeparator", false)
  result.acceptsNextWord = jBool(p, "acceptsNextWord", false)
  result.refuseFalse = jBool(p, "refuseFalse", false)
  result.dynamicCompletion = jBool(p, "dynamicCompletion", false)
  result.completer = jStr(p, "completer")

  result.declaredIn = jStrSeq(p, "declaredIn")
  if p.hasKey("inherited"):
    result.inherited = jBool(p, "inherited")
  elif p.hasKey("declaredIn"):
    result.inherited = result.declaredIn != cmdPath
  else:
    result.declaredIn = cmdPath
    result.inherited = false

  result.exclusiveGroup = jStr(p, "exclusiveGroup")
  result.conflictsWith = jStrSeq(p, "conflictsWith")
  result.requiresParams = jStrSeq(p, "requires")
  if result.requiresParams.len == 0:
    result.requiresParams = jStrSeq(p, "requiresParams")
  result.implies = parsePairEffects(p, "implies")
  result.alsoSets = parsePairEffects(p, "alsoSets")
  result.help = jStr(p, "help", jStr(p, "summary", jStr(p, "description")))
  result.longHelp = jStr(p, "longHelp", jStr(p, "long_help"))

proc parseClispecCommand(node: JsonNode; parentPath: seq[string]; isRoot: bool): CliCommandSpec =
  let name = jStr(node, "name")
  let path =
    if node.hasKey("path") and node["path"].kind == JArray:
      jStrSeq(node, "path")
    elif isRoot:
      @[]
    else:
      parentPath & @[name]

  result.name = name
  result.path = path
  result.aliases = jStrSeq(node, "aliases")
  result.usage = jStr(node, "usage")
  result.help = jStr(node, "help", jStr(node, "summary", jStr(node, "about")))
  result.longHelp = jStr(node, "longHelp", jStr(node, "long_help", jStr(node, "description")))
  result.group = jStr(node, "group")
  result.tier = parseTier(jStr(node, "tier", "primary"))
  result.visibility = parseVisibility(jStr(node, "visibility", "shown"))
  result.stability = parseStability(jStr(node, "stability", "stable"))
  result.shadowedByWord = jBool(node, "shadowedByWord", false)

  let paramsNode =
    if node.hasKey("parameters"): node["parameters"]
    elif node.hasKey("params"): node["params"]
    else: nil
  if paramsNode != nil and paramsNode.kind == JArray:
    var posIdx = 0
    for p in paramsNode.items:
      if p.kind != JObject: continue
      var spec = parseClispecParam(p, path)
      if spec.kind == cpkPositional and not p.hasKey("position"):
        spec.position = posIdx
        inc posIdx
      result.params.add spec

  # Optional `mutualExclusionGroups` array at command level (cli-ref/1)
  if node.hasKey("mutualExclusionGroups") and node["mutualExclusionGroups"].kind == JArray:
    for g in node["mutualExclusionGroups"].items:
      if g.kind != JObject: continue
      let gId = jStr(g, "id", jStr(g, "name"))
      let members = jStrSeq(g, "params")
      for i in 0 ..< result.params.len:
        if result.params[i].name in members:
          if result.params[i].exclusiveGroup.len == 0:
            result.params[i].exclusiveGroup = gId

  if node.hasKey("retired"):
    result.retired = parseRetired(node["retired"])
  if node.hasKey("examples"):
    result.examples = parseExamples(node["examples"])
  if node.hasKey("outputExamples") and node["outputExamples"].kind == JArray:
    result.examples.add parseExamples(node["outputExamples"])
  if node.hasKey("exitCodes"):
    result.exitCodes = parseExitCodes(node["exitCodes"])

  let subsNode =
    if node.hasKey("commands"): node["commands"]
    elif node.hasKey("subcommands"): node["subcommands"]
    else: nil
  if subsNode != nil and subsNode.kind == JArray:
    for sub in subsNode.items:
      if sub.kind != JObject: continue
      result.subcommands.add parseClispecCommand(sub, path, isRoot = false)

proc ingestClispecHelpOrRef(doc: JsonNode): CliReferenceSpec =
  result.program = jStr(doc, "program", jStr(doc, "name"))
  result.version = jStr(doc, "version")
  result.summary = jStr(doc, "summary", jStr(doc, "about", jStr(doc, "description")))

  if doc.hasKey("conventions"):
    let conv = doc["conventions"]
    if conv.kind == JArray:
      for it in conv.items:
        if it.kind == JObject:
          result.conventions.add (jStr(it, "source"), jStr(it, "style"))
    elif conv.kind == JObject:
      for k, v in conv.fields:
        result.conventions.add (k, if v.kind == JString: v.getStr() else: $v)

  if doc.hasKey("parsing") and doc["parsing"].kind == JObject:
    let parsing = doc["parsing"]
    result.flagMatching = jStr(parsing, "flagMatching", "exact")
    result.commandMatching = jStr(parsing, "commandMatching", "exact")
    result.parseRules = jStrSeq(parsing, "rules")
  else:
    result.flagMatching = "exact"
    result.commandMatching = "exact"

  if doc.hasKey("exitCodes"):
    result.defaultExitCodes = parseExitCodes(doc["exitCodes"])
  elif doc.hasKey("defaultExitCodes"):
    result.defaultExitCodes = parseExitCodes(doc["defaultExitCodes"])

  let cmdNode =
    if doc.hasKey("command") and doc["command"].kind == JObject: doc["command"]
    elif doc.hasKey("root") and doc["root"].kind == JObject: doc["root"]
    else: doc

  result.root = parseClispecCommand(cmdNode, @[], isRoot = true)
  if result.program.len == 0:
    result.program = result.root.name
  if result.root.name.len == 0:
    result.root.name = result.program
  if result.summary.len == 0:
    result.summary = result.root.help

# --- 2. Rust `clap` structured JSON (`clap-json/1`) ingestion -------------

proc parseClapArg(a: JsonNode; cmdPath: seq[string]; isGlobal: bool; posIdx: var int): CliParamSpec =
  let id = jStr(a, "id", jStr(a, "name"))
  let longName = jStr(a, "long")
  let shortName = jStr(a, "short")
  let isFlag = longName.len > 0 or shortName.len > 0

  result.name = id
  result.kind = if isFlag: cpkFlag else: cpkPositional
  if longName.len > 0: result.spellings.add "--" & longName
  if shortName.len > 0: result.spellings.add "-" & shortName
  if not isFlag:
    result.position = posIdx
    inc posIdx

  let action = jStr(a, "action", "").toLowerAscii()
  if action in ["settrue", "setfalse", "help", "version"]:
    result.valueMode = cvmNone
  elif action == "count":
    result.valueMode = cvmNone
    result.counted = true
  elif action == "append":
    result.valueMode = cvmRequired
    result.isList = true
  elif isFlag:
    let takesVal = jBool(a, "takes_value", true)
    result.valueMode = if takesVal: cvmRequired else: cvmNone
  else:
    result.valueMode = cvmRequired

  result.placeholder = jStr(a, "value_name")
  if a.hasKey("value_parser"):
    let vp = a["value_parser"]
    if vp.kind == JObject:
      result.choices = jStrSeq(vp, "possible_values")
      if result.choices.len == 0:
        result.choices = jStrSeq(vp, "choices")
    elif vp.kind == JArray:
      for it in vp.items:
        if it.kind == JString: result.choices.add it.getStr()
  if result.choices.len == 0:
    result.choices = jStrSeq(a, "possible_values")

  result.required = jBool(a, "required", false)
  if a.hasKey("default_value") and a["default_value"].kind != JNull:
    result.hasDefault = true
    result.defaultVal = jStr(a, "default_value")
  elif a.hasKey("default_values") and a["default_values"].kind == JArray and a["default_values"].len > 0:
    result.hasDefault = true
    result.defaultVal = jStrSeq(a, "default_values").join(",")

  result.envVars = jStrSeq(a, "env")
  result.group = jStr(a, "help_heading")
  result.visibility = if jBool(a, "hide", false): cvHidden else: cvShown
  result.conflictsWith = jStrSeq(a, "conflicts_with")
  result.requiresParams = jStrSeq(a, "requires")
  result.help = jStr(a, "help")
  result.longHelp = jStr(a, "long_help")
  result.declaredIn = cmdPath
  result.inherited = isGlobal

proc parseClapCommand(node: JsonNode; parentPath: seq[string];
                      inheritedGlobals: seq[CliParamSpec]; isRoot: bool): CliCommandSpec =
  let name = jStr(node, "name")
  let path = if isRoot: @[] else: parentPath & @[name]
  result.name = name
  result.path = path
  result.aliases = jStrSeq(node, "aliases")
  result.help = jStr(node, "about", jStr(node, "help"))
  result.longHelp = jStr(node, "long_about")
  result.visibility = if jBool(node, "hide", false): cvHidden else: cvShown

  var myGlobals: seq[CliParamSpec] = inheritedGlobals
  var posIdx = 0
  if node.hasKey("args") and node["args"].kind == JArray:
    for a in node["args"].items:
      if a.kind != JObject: continue
      var spec = parseClapArg(a, path, isGlobal = false, posIdx)
      result.params.add spec
      if jBool(a, "global", false):
        var globCopy = spec
        globCopy.inherited = true
        myGlobals.add globCopy

  # Append inherited global flags not already shadowed locally.
  var localNames = initHashSet[string]()
  for p in result.params: localNames.incl p.name
  for g in inheritedGlobals:
    if g.name notin localNames:
      result.params.add g

  # Map `arg_groups` (exclusive groups)
  if node.hasKey("arg_groups") and node["arg_groups"].kind == JArray:
    for g in node["arg_groups"].items:
      if g.kind != JObject: continue
      let gId = jStr(g, "id")
      let multiple = jBool(g, "multiple", false)
      let members = jStrSeq(g, "args")
      if not multiple and gId.len > 0:
        for i in 0 ..< result.params.len:
          if result.params[i].name in members:
            result.params[i].exclusiveGroup = gId

  if node.hasKey("subcommands") and node["subcommands"].kind == JArray:
    for sub in node["subcommands"].items:
      if sub.kind != JObject: continue
      result.subcommands.add parseClapCommand(sub, path, myGlobals, isRoot = false)

proc ingestClapJson(doc: JsonNode): CliReferenceSpec =
  result.program = jStr(doc, "name")
  result.version = jStr(doc, "version")
  result.summary = jStr(doc, "about")
  result.flagMatching = "exact"
  result.commandMatching = "exact"
  result.root = parseClapCommand(doc, @[], @[], isRoot = true)

# --- Optional sidecar overlay (`cli-ref-overlay/1`) -----------------------

proc applyCommandOverlay(cmd: var CliCommandSpec; overlayCmd: JsonNode) =
  if overlayCmd == nil or overlayCmd.kind != JObject: return
  if overlayCmd.hasKey("stability"):
    cmd.stability = parseStability(jStr(overlayCmd, "stability"))
  if overlayCmd.hasKey("tier"):
    cmd.tier = parseTier(jStr(overlayCmd, "tier"))
  if overlayCmd.hasKey("exitCodes"):
    cmd.exitCodes.add parseExitCodes(overlayCmd["exitCodes"])
  if overlayCmd.hasKey("examples"):
    cmd.examples.add parseExamples(overlayCmd["examples"])
  if overlayCmd.hasKey("outputExamples"):
    cmd.examples.add parseExamples(overlayCmd["outputExamples"])
  if overlayCmd.hasKey("mutualExclusionGroups") and overlayCmd["mutualExclusionGroups"].kind == JArray:
    for g in overlayCmd["mutualExclusionGroups"].items:
      if g.kind != JObject: continue
      let gId = jStr(g, "id", jStr(g, "name"))
      let members = jStrSeq(g, "params")
      for i in 0 ..< cmd.params.len:
        if cmd.params[i].name in members:
          cmd.params[i].exclusiveGroup = gId

proc findAndApplyOverlay(cmd: var CliCommandSpec; targetPath: seq[string]; overlayCmd: JsonNode): bool =
  if cmd.path == targetPath:
    applyCommandOverlay(cmd, overlayCmd)
    return true
  for i in 0 ..< cmd.subcommands.len:
    if findAndApplyOverlay(cmd.subcommands[i], targetPath, overlayCmd):
      return true
  false

proc applyCliOverlay*(spec: var CliReferenceSpec; overlayJson: string): seq[string] =
  if overlayJson.strip().len == 0: return @[]
  try:
    let doc = parseJson(overlayJson)
    if doc.kind != JObject:
      return @["overlay root must be a JSON object"]
    if doc.hasKey("exitCodes"):
      spec.defaultExitCodes.add parseExitCodes(doc["exitCodes"])
    if doc.hasKey("commands") and doc["commands"].kind == JObject:
      for pathKey, cmdOverlay in doc["commands"].fields:
        let targetPath =
          if pathKey == "" or pathKey == "root": @[]
          else: pathKey.splitWhitespace()
        discard findAndApplyOverlay(spec.root, targetPath, cmdOverlay)
  except CatchableError as e:
    return @["failed to parse CLI overlay: " & e.msg]
  except:
    return @["failed to parse CLI overlay: " & getCurrentExceptionMsg()]

# --- Public tolerant entry point ------------------------------------------

proc ingestCliSpec*(raw: string): CliSpecIngest =
  ## Tolerant dual-target CLI schema ingestion. Auto-detects `clispec-help/1`,
  ## `cli-ref/1`, and `clap-json/1`. Never raises on malformed JSON.
  if raw.strip().len == 0:
    return CliSpecIngest(ok: false, errors: @["empty CLI spec document"])

  var doc: JsonNode
  try:
    doc = parseJson(raw)
  except CatchableError as e:
    return CliSpecIngest(ok: false, errors: @["failed to parse CLI JSON: " & e.msg])
  except:
    return CliSpecIngest(ok: false, errors: @["failed to parse CLI JSON: " & getCurrentExceptionMsg()])

  if doc == nil or doc.kind != JObject:
    return CliSpecIngest(ok: false, errors: @["CLI spec root must be a JSON object"])

  try:
    let schema = jStr(doc, "schema")
    if schema == "clispec-help/1" or schema == "cli-ref/1":
      result.spec = ingestClispecHelpOrRef(doc)
      result.ok = true
    elif doc.hasKey("clap_version") or (doc.hasKey("args") and doc.hasKey("subcommands")):
      result.spec = ingestClapJson(doc)
      result.ok = true
    elif doc.hasKey("command") or doc.hasKey("parameters") or doc.hasKey("commands"):
      result.spec = ingestClispecHelpOrRef(doc)
      result.ok = true
    else:
      return CliSpecIngest(ok: false,
        errors: @["unrecognized CLI schema: expected clispec-help/1, cli-ref/1, or clap JSON"])
  except CatchableError as e:
    return CliSpecIngest(ok: false, errors: @["failed to build CLI model: " & e.msg])
  except:
    return CliSpecIngest(ok: false, errors: @["failed to build CLI model: " & getCurrentExceptionMsg()])
