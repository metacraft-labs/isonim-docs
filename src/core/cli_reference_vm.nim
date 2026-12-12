## isonim-docs Layer 3 — Pure Reactive Headless ViewModel for CLI Reference
## (`CliReferenceVM`).
##
## Imports ONLY `std/[strutils, tables, sets, algorithm]`,
## `isonim/core/[signals, computation]`, `isonim/content/anchors`, and
## `./clispec_ingest`. Zero DOM, CSS, or filesystem imports — compiles and
## passes Tier-1 unit tests identically on `nim c` and `nim js`.

import std/[strutils, tables, sets, algorithm]
import isonim/core/[signals, computation]
export signals, computation
import isonim/content/anchors
import ./clispec_ingest
import ./routes

type
  CliFlagScope* = enum
    cfsAll
    cfsRequired
    cfsLocal
    cfsInherited
    cfsEnvBacked

  CliShellDialect* = enum
    csdSh
    csdPwsh

  CliOutputMode* = enum
    comLive
    comDryRun

  CliBuilderValue* = object
    enabled*: bool
    value*: string
    count*: int         ## for counted flags (-v, -vv, -vvv)
    negated*: bool      ## true when negation spelling (--no-flag) is chosen
    envOverride*: bool  ## true when setting via environment variable instead of CLI flag

  CliStorageGet* = proc(key: string): string {.closure.}
  CliStorageSet* = proc(key, value: string) {.closure.}
  CliScheduleReset* = proc(delayMs: int; cb: proc() {.closure.}) {.closure.}

  CliTreeNode* = object
    anchorId*: string
    name*: string
    fullPath*: seq[string]
    depth*: int
    group*: string
    tier*: CliTier
    stability*: CliStability
    summary*: string
    isActive*: bool

  CliFlagGroup* = object
    title*: string
    params*: seq[tuple[anchorId: string, spec: CliParamSpec]]

  CliEnvMatrixRow* = object
    envVar*: string
    paramName*: string
    flagSpelling*: string
    paramAnchorId*: string
    configKey*: string
    hasDefault*: bool
    defaultVal*: string
    precedence*: string

  CliConflictDiagnostic* = object
    kind*: string               ## "exclusive" | "conflicts" | "requires"
    paramA*: string
    paramB*: string
    groupId*: string
    message*: string

  CliSideEffectNote* = object
    kind*: string               ## "implies" | "alsoSets"
    sourceParam*: string
    targetParam*: string
    targetValue*: string
    message*: string

  CliSynopsisLine* = object
    shell*: CliShellDialect
    commandText*: string
    conflicts*: seq[CliConflictDiagnostic]
    effectiveSideEffects*: seq[CliSideEffectNote]

  CliCompletionSnippet* = object
    shellLabel*: string         ## "Bash", "Zsh", "Fish", "PowerShell"
    lang*: string               ## "bash", "pwsh"
    code*: string

  CliCommandViewModel* = object
    anchorId*: string
    cmdSlug*: string
    fullCommand*: string
    path*: seq[string]
    aliases*: seq[string]
    usage*: string
    help*: string
    longHelp*: string
    group*: string
    tier*: CliTier
    stability*: CliStability
    shadowedByWord*: bool
    positionals*: seq[tuple[anchorId: string, spec: CliParamSpec]]
    localFlagGroups*: seq[CliFlagGroup]
    inheritedFlagGroups*: seq[CliFlagGroup]
    retiredEntries*: seq[CliRetiredSpec]
    examples*: seq[CliExampleSpec]
    envMatrix*: seq[CliEnvMatrixRow]
    exitCodeMatrix*: seq[CliExitCodeSpec]

  CliReferenceVM* = ref object
    spec*: CliReferenceSpec
    errors*: seq[string]
    # 9 reactive state signals per cli-reference.org
    activeCommandPath*: Signal[seq[string]]
    flagQuery*: Signal[string]
    flagFilterScope*: Signal[CliFlagScope]
    showInternal*: Signal[bool]
    showSecondary*: Signal[bool]
    selectedShell*: Signal[CliShellDialect]
    builderValues*: Signal[Table[string, CliBuilderValue]]
    activeExampleOutputs*: Signal[Table[string, CliOutputMode]]
    copiedId*: Signal[string]
    # Derived memos
    commandTree*: Memo[seq[CliTreeNode]]
    visibleCommands*: Memo[seq[CliCommandViewModel]]
    # Pure seam callbacks
    storageGet: CliStorageGet
    storageSet: CliStorageSet
    scheduleReset: CliScheduleReset

const
  cliShellStorageKey* = "isonim-docs-cli-shell"
  cliCopyResetMs* = 1500

# --- Deterministic anchor minting via AnchorIdRegistry --------------------

proc cmdSlugForPath*(path: seq[string]): string =
  if path.len == 0: "root"
  else: slugifyHeadingText(path.join(" "))

proc mintCommandAnchor*(reg: var AnchorIdRegistry; path: seq[string]): string =
  let base = if path.len == 0: "root" else: path.join(" ")
  "cmd-" & reg.nextId(base)

proc mintParamAnchor*(reg: var AnchorIdRegistry; cmdSlug, paramName: string): string =
  "flag-" & reg.nextId(cmdSlug & " " & paramName)

proc collectCliAnchors(cmd: CliCommandSpec; reg: var AnchorIdRegistry; acc: var seq[string]) =
  if cmd.visibility == cvHidden: return
  let cmdAnchor = mintCommandAnchor(reg, cmd.path)
  let cSlug = cmdAnchor[4 .. ^1]
  acc.add cmdAnchor
  for p in cmd.params:
    if p.visibility == cvHidden: continue
    acc.add mintParamAnchor(reg, cSlug, p.name)
  for sub in cmd.subcommands:
    collectCliAnchors(sub, reg, acc)

proc cliAnchorIds*(spec: CliReferenceSpec): seq[string] =
  var reg = newAnchorIdRegistry()
  collectCliAnchors(spec.root, reg, result)

proc collectCliIndexEntries(program: string; cmd: CliCommandSpec;
                            reg: var AnchorIdRegistry; routePath: string;
                            index: var Table[string, string]) =
  if cmd.visibility == cvHidden: return
  let cmdAnchor = mintCommandAnchor(reg, cmd.path)
  let cSlug = cmdAnchor[4 .. ^1]
  let cmdHref = routeUrl(routePath & "#" & cmdAnchor)
  let fullCmd = (if cmd.path.len == 0: program else: program & " " & cmd.path.join(" ")).strip()
  if fullCmd.len > 0 and not index.hasKey(fullCmd):
    index[fullCmd] = cmdHref
  if cmd.path.len > 0:
    let subKey = cmd.path.join(" ")
    if not index.hasKey(subKey): index[subKey] = cmdHref

  for p in cmd.params:
    if p.visibility == cvHidden: continue
    let pAnchor = mintParamAnchor(reg, cSlug, p.name)
    let pHref = routeUrl(routePath & "#" & pAnchor)
    for sp in p.spellings:
      let q = (fullCmd & " " & sp).strip()
      if not index.hasKey(q): index[q] = pHref
    let byName = (fullCmd & " " & p.name).strip()
    if not index.hasKey(byName): index[byName] = pHref

  for sub in cmd.subcommands:
    collectCliIndexEntries(program, sub, reg, routePath, index)

proc addCliIndexEntries*(index: var Table[string, string]; spec: CliReferenceSpec;
                         routePath: string) =
  var reg = newAnchorIdRegistry()
  collectCliIndexEntries(spec.program, spec.root, reg, routePath, index)

# --- Injection-safe Shell Quoting (POSIX sh & PowerShell) -----------------

proc needsShQuoting(s: string): bool =
  if s.len == 0: return true
  for c in s:
    if c notin {'a'..'z', 'A'..'Z', '0'..'9', '-', '_', '.', '/', ':', '@', '+', ','}:
      return true
  false

proc quoteSh*(val: string): string =
  ## Injection-safe POSIX / Bash / Zsh single-quoted escaping.
  ## Wraps non-trivial values (spaces, `$`, quotes, semicolons, newlines, etc.)
  ## in `'...'` with `'` escaped as `'\''`.
  if not needsShQuoting(val):
    return val
  result = "'"
  for c in val:
    if c == '\'': result.add "'\\''"
    else: result.add c
  result.add "'"

proc quotePwsh*(val: string): string =
  ## Injection-safe PowerShell escaping.
  ## Always uses single-quoted literals (`'val'` with `'` -> `''`) so `$var`
  ## and `$(...)` NEVER interpolate. If newlines are present, encodes via
  ## double-quoted string with `$`, `` ` ``, `"`, `\r`, `\n` escaped as
  ## backtick escapes so zero interpolation can occur.
  if '\n' in val or '\r' in val:
    result = "\""
    for c in val:
      case c
      of '`': result.add "``"
      of '"': result.add "`\""
      of '$': result.add "`$"
      of '\n': result.add "`n"
      of '\r': result.add "`r"
      else: result.add c
    result.add "\""
  else:
    result = "'"
    for c in val:
      if c == '\'': result.add "''"
      else: result.add c
    result.add "'"

proc synthesizePwshCommand*(shCmd: string): string =
  ## Synthesizes a clean PowerShell equivalent from a POSIX example when no
  ## explicit `commandPwsh` was authored. Converts leading `ENV=val` prefixes
  ## into scoped `try { $env:ENV = ... } finally { Remove-Item ... }`.
  let trimmed = shCmd.strip()
  if trimmed.len == 0: return ""
  let parts = trimmed.splitWhitespace()
  var envAssigns: seq[tuple[k, v: string]] = @[]
  var idx = 0
  while idx < parts.len:
    let eq = parts[idx].find('=')
    if eq > 0 and not parts[idx].startsWith("-"):
      let k = parts[idx][0 ..< eq]
      var isEnvName = true
      for c in k:
        if c notin {'A'..'Z', 'a'..'z', '0'..'9', '_'}:
          isEnvName = false
          break
      if isEnvName:
        let rawVal = parts[idx][eq + 1 .. ^1].strip(chars = {'\'', '"'})
        envAssigns.add (k, rawVal)
        inc idx
        continue
    break
  if envAssigns.len == 0:
    return trimmed
  let restCmd = parts[idx .. ^1].join(" ")
  var sets: seq[string] = @[]
  var removes: seq[string] = @[]
  for (k, v) in envAssigns:
    sets.add "$env:" & k & " = " & quotePwsh(v)
    removes.add "Remove-Item Env:" & k & " -ErrorAction SilentlyContinue"
  "try { " & sets.join("; ") & "; " & restCmd & " } finally { " & removes.join("; ") & " }"

# --- Shell completion snippet generator -----------------------------------

proc completionSnippetsFor*(spec: CliReferenceSpec): seq[CliCompletionSnippet] =
  let prog = if spec.program.len > 0: spec.program else: "cli"
  @[
    CliCompletionSnippet(
      shellLabel: "Bash",
      lang: "bash",
      code: "# Add to ~/.bashrc\neval \"$(" & prog & " completions bash)\""),
    CliCompletionSnippet(
      shellLabel: "Zsh",
      lang: "bash",
      code: "# Add to ~/.zshrc\neval \"$(" & prog & " completions zsh)\""),
    CliCompletionSnippet(
      shellLabel: "Fish",
      lang: "bash",
      code: "# Save to ~/.config/fish/completions/" & prog & ".fish\n" & prog & " completions fish | source"),
    CliCompletionSnippet(
      shellLabel: "PowerShell",
      lang: "pwsh",
      code: "# Add to $PROFILE\n" & prog & " completions powershell | Out-String | Invoke-Expression")
  ]

# --- Pure filtering, grouping, env matrix, exit code matrix ---------------

proc matchesScope(p: CliParamSpec; scope: CliFlagScope): bool =
  case scope
  of cfsAll: true
  of cfsRequired: p.required
  of cfsLocal: not p.inherited
  of cfsInherited: p.inherited
  of cfsEnvBacked: p.envVars.len > 0

proc matchesQuery(p: CliParamSpec; qLower: string): bool =
  if qLower.len == 0: return true
  if qLower in p.name.toLowerAscii(): return true
  if qLower in p.help.toLowerAscii(): return true
  if qLower in p.longHelp.toLowerAscii(): return true
  if qLower in p.group.toLowerAscii(): return true
  for sp in p.spellings:
    if qLower in sp.toLowerAscii(): return true
  if p.negation.len > 0 and qLower in p.negation.toLowerAscii(): return true
  for ev in p.envVars:
    if qLower in ev.toLowerAscii(): return true
  for ck in p.configKeys:
    if qLower in ck.key.toLowerAscii() or qLower in ck.source.toLowerAscii(): return true
  false

proc groupFlags(params: seq[tuple[anchorId: string, spec: CliParamSpec]];
                defaultGroupTitle: string): seq[CliFlagGroup] =
  var order: seq[string] = @[]
  var buckets = initTable[string, seq[tuple[anchorId: string, spec: CliParamSpec]]]()
  for item in params:
    let grp = if item.spec.group.len > 0: item.spec.group else: defaultGroupTitle
    if not buckets.hasKey(grp):
      order.add grp
      buckets[grp] = @[]
    buckets[grp].add item
  for g in order:
    result.add CliFlagGroup(title: g, params: buckets[g])

proc buildEnvMatrix(params: seq[tuple[anchorId: string, spec: CliParamSpec]]): seq[CliEnvMatrixRow] =
  var seen = initHashSet[string]()
  for item in params:
    let p = item.spec
    let flagSp = if p.spellings.len > 0: p.spellings[0] else: p.name
    var cfgStr = ""
    if p.configKeys.len > 0:
      var parts: seq[string] = @[]
      for ck in p.configKeys:
        parts.add(if ck.source.len > 0: ck.source & ":" & ck.key else: ck.key)
      cfgStr = parts.join(", ")
    var chain: seq[string] = @["CLI flag", "Env var"]
    if cfgStr.len > 0: chain.add "Config file"
    if p.hasDefault: chain.add "Default"
    let prec = chain.join(" > ")
    for ev in p.envVars:
      if ev notin seen:
        seen.incl ev
        result.add CliEnvMatrixRow(
          envVar: ev,
          paramName: p.name,
          flagSpelling: flagSp,
          paramAnchorId: item.anchorId,
          configKey: cfgStr,
          hasDefault: p.hasDefault,
          defaultVal: p.defaultVal,
          precedence: prec)

proc mergeExitCodes(specDefaults, cmdOverrides: seq[CliExitCodeSpec]): seq[CliExitCodeSpec] =
  var byCode = initTable[int, CliExitCodeSpec]()
  for e in specDefaults:
    byCode[e.code] = e
  for e in cmdOverrides:
    byCode[e.code] = e
  for _, v in byCode:
    result.add v
  result.sort(proc(a, b: CliExitCodeSpec): int = cmp(a.code, b.code))

proc buildCommandTreeRec(cmd: CliCommandSpec; reg: var AnchorIdRegistry;
                         depth: int; activePath: seq[string];
                         showInternal, showSecondary: bool;
                         acc: var seq[CliTreeNode]) =
  if cmd.visibility == cvHidden: return
  if cmd.visibility == cvInternal and not showInternal: return
  if depth > 0 and cmd.tier == ctSecondary and not showSecondary: return
  let anchor = mintCommandAnchor(reg, cmd.path)
  acc.add CliTreeNode(
    anchorId: anchor,
    name: cmd.name,
    fullPath: cmd.path,
    depth: depth,
    group: cmd.group,
    tier: cmd.tier,
    stability: cmd.stability,
    summary: cmd.help,
    isActive: cmd.path == activePath)
  # Mint param anchors in same order to keep registry identical? No — tree uses
  # a dedicated command registry or skips params; wait: command anchors start with
  # "cmd-" while param anchors start with "flag-", so they never collide in `reg`!
  for sub in cmd.subcommands:
    buildCommandTreeRec(sub, reg, depth + 1, activePath, showInternal, showSecondary, acc)

proc buildVisibleCommandsRec(program: string; defaultExits: seq[CliExitCodeSpec];
                             cmd: CliCommandSpec; reg: var AnchorIdRegistry;
                             depth: int; qLower: string; scope: CliFlagScope;
                             showInternal, showSecondary: bool;
                             acc: var seq[CliCommandViewModel]) =
  if cmd.visibility == cvHidden: return
  if cmd.visibility == cvInternal and not showInternal: return
  if depth > 0 and cmd.tier == ctSecondary and not showSecondary: return

  let cmdAnchor = mintCommandAnchor(reg, cmd.path)
  let cSlug = cmdAnchor[4 .. ^1]
  let fullCmd = (if cmd.path.len == 0: program else: program & " " & cmd.path.join(" ")).strip()

  var allVisibleParams: seq[tuple[anchorId: string, spec: CliParamSpec]] = @[]
  var positionals: seq[tuple[anchorId: string, spec: CliParamSpec]] = @[]
  var localFlags: seq[tuple[anchorId: string, spec: CliParamSpec]] = @[]
  var inheritedFlags: seq[tuple[anchorId: string, spec: CliParamSpec]] = @[]

  for p in cmd.params:
    if p.visibility == cvHidden: continue
    let pAnchor = mintParamAnchor(reg, cSlug, p.name)
    if p.visibility == cvInternal and not showInternal: continue
    allVisibleParams.add (pAnchor, p)
    if p.kind == cpkPositional:
      if matchesQuery(p, qLower):
        positionals.add (pAnchor, p)
    else:
      if matchesScope(p, scope) and matchesQuery(p, qLower):
        if p.inherited:
          inheritedFlags.add (pAnchor, p)
        else:
          localFlags.add (pAnchor, p)

  positionals.sort(proc(a, b: tuple[anchorId: string, spec: CliParamSpec]): int =
    cmp(a.spec.position, b.spec.position))

  acc.add CliCommandViewModel(
    anchorId: cmdAnchor,
    cmdSlug: cSlug,
    fullCommand: fullCmd,
    path: cmd.path,
    aliases: cmd.aliases,
    usage: cmd.usage,
    help: cmd.help,
    longHelp: cmd.longHelp,
    group: cmd.group,
    tier: cmd.tier,
    stability: cmd.stability,
    shadowedByWord: cmd.shadowedByWord,
    positionals: positionals,
    localFlagGroups: groupFlags(localFlags, "Options"),
    inheritedFlagGroups: groupFlags(inheritedFlags, "Global Options"),
    retiredEntries: cmd.retired,
    examples: cmd.examples,
    envMatrix: buildEnvMatrix(allVisibleParams),
    exitCodeMatrix: mergeExitCodes(defaultExits, cmd.exitCodes))

  for sub in cmd.subcommands:
    buildVisibleCommandsRec(program, defaultExits, sub, reg, depth + 1,
      qLower, scope, showInternal, showSecondary, acc)

# --- Live Synopsis Builder + Conflict & Side-Effect Diagnostics -----------

proc findCommandByAnchor(cmd: CliCommandSpec; reg: var AnchorIdRegistry;
                         targetAnchor: string): tuple[found: bool, cmd: CliCommandSpec] =
  if cmd.visibility == cvHidden: return (false, CliCommandSpec())
  let anchor = mintCommandAnchor(reg, cmd.path)
  if anchor == targetAnchor:
    return (true, cmd)
  for sub in cmd.subcommands:
    let r = findCommandByAnchor(sub, reg, targetAnchor)
    if r.found: return r
  (false, CliCommandSpec())

proc builderKey*(cmdAnchor, paramName: string): string =
  cmdAnchor & ":" & paramName

proc formatFlagToken(p: CliParamSpec; bv: CliBuilderValue; shell: CliShellDialect): seq[string] =
  let q = proc(v: string): string =
    if shell == csdSh: quoteSh(v) else: quotePwsh(v)
  let primary = if p.spellings.len > 0: p.spellings[0] else: "--" & p.name
  if p.counted:
    let cnt = max(1, bv.count)
    # Use short flag repeated (e.g. -vvv) when a 2-char short spelling exists.
    var shortSp = ""
    for sp in p.spellings:
      if sp.len == 2 and sp[0] == '-' and sp[1] != '-':
        shortSp = sp
        break
    if shortSp.len == 2:
      return @["-" & repeat(shortSp[1], cnt)]
    else:
      for _ in 0 ..< cnt: result.add primary
      return result

  if p.valueMode == cvmNone:
    if bv.negated and not p.refuseFalse:
      if p.negation.len > 0:
        return @[p.negation]
      else:
        return @[primary & "=false"]
    return @[primary]

  if p.valueMode == cvmOptional and bv.value.len == 0:
    return @[primary]

  let val = if bv.value.len > 0: bv.value
            elif p.hasDefault: p.defaultVal
            elif p.choices.len > 0: p.choices[0]
            elif p.placeholder.len > 0: p.placeholder
            else: "<value>"
  let quoted = q(val)
  case p.format
  of cafEquals:
    @[primary & "=" & quoted]
  of cafConcat:
    @[primary & quoted]
  of cafSeparate:
    if p.valueMode == cvmOptional and not p.acceptsNextWord:
      @[primary & "=" & quoted]
    else:
      @[primary, quoted]

proc liveSynopsisFor*(vm: CliReferenceVM; cmdAnchor: string): CliSynopsisLine =
  let shell = vm.selectedShell.val
  let values = vm.builderValues.val
  result.shell = shell

  var reg = newAnchorIdRegistry()
  let (found, cmd) = findCommandByAnchor(vm.spec.root, reg, cmdAnchor)
  if not found:
    result.commandText = vm.spec.program
    return

  let baseCmd = (if cmd.path.len == 0: vm.spec.program
                 else: vm.spec.program & " " & cmd.path.join(" ")).strip()

  var activeByName = initTable[string, CliBuilderValue]()
  var paramByName = initTable[string, CliParamSpec]()
  for p in cmd.params:
    paramByName[p.name] = p
    let k = builderKey(cmdAnchor, p.name)
    if values.hasKey(k) and values[k].enabled:
      activeByName[p.name] = values[k]

  # 1. Conflict detection: exclusiveGroup, conflictsWith, requiresParams.
  var seenPairs = initHashSet[string]()
  for p in cmd.params:
    if not activeByName.hasKey(p.name): continue
    # Mutual exclusion groups
    if p.exclusiveGroup.len > 0:
      for other in cmd.params:
        if other.name == p.name or not activeByName.hasKey(other.name): continue
        if other.exclusiveGroup == p.exclusiveGroup:
          let pairKey = if p.name < other.name: p.name & "|" & other.name
                        else: other.name & "|" & p.name
          if pairKey notin seenPairs:
            seenPairs.incl pairKey
            result.conflicts.add CliConflictDiagnostic(
              kind: "exclusive",
              paramA: p.name,
              paramB: other.name,
              groupId: p.exclusiveGroup,
              message: "Mutually exclusive flags (" & p.exclusiveGroup & "): " &
                p.name & " cannot be used with " & other.name)
    # Explicit conflictsWith
    for conf in p.conflictsWith:
      if activeByName.hasKey(conf):
        let pairKey = if p.name < conf: p.name & "|" & conf else: conf & "|" & p.name
        if pairKey notin seenPairs:
          seenPairs.incl pairKey
          result.conflicts.add CliConflictDiagnostic(
            kind: "conflicts",
            paramA: p.name,
            paramB: conf,
            message: p.name & " conflicts with " & conf)
    # Missing required peers
    for reqPeer in p.requiresParams:
      if not activeByName.hasKey(reqPeer):
        result.conflicts.add CliConflictDiagnostic(
          kind: "requires",
          paramA: p.name,
          paramB: reqPeer,
          message: p.name & " requires " & reqPeer)

    # 2. Effective side effects (`implies` and `alsoSets`)
    for imp in p.implies:
      let sp = if p.spellings.len > 0: p.spellings[0] else: p.name
      result.effectiveSideEffects.add CliSideEffectNote(
        kind: "implies",
        sourceParam: p.name,
        targetParam: imp.param,
        targetValue: imp.value,
        message: sp & " implies " & imp.param & "=" & imp.value)
    for also in p.alsoSets:
      let sp = if p.spellings.len > 0: p.spellings[0] else: p.name
      result.effectiveSideEffects.add CliSideEffectNote(
        kind: "alsoSets",
        sourceParam: p.name,
        targetParam: also.param,
        targetValue: also.value,
        message: sp & " also sets " & also.param & "=" & also.value)

  # 3. Assemble tokens: env prefixes, base command, flags, positionals, afterSeparator.
  var envPairs: seq[tuple[name, val: string]] = @[]
  var flagTokens: seq[string] = @[]
  var posTokens: seq[string] = @[]
  var afterSepTokens: seq[string] = @[]

  for p in cmd.params:
    if p.visibility == cvHidden: continue
    if p.kind == cpkFlag:
      if activeByName.hasKey(p.name):
        let bv = activeByName[p.name]
        if bv.envOverride and p.envVars.len > 0:
          let v = if bv.value.len > 0: bv.value else: "1"
          envPairs.add (p.envVars[0], v)
        else:
          flagTokens.add formatFlagToken(p, bv, shell)
    else:
      if activeByName.hasKey(p.name):
        let bv = activeByName[p.name]
        let v = if bv.value.len > 0: bv.value
                elif p.placeholder.len > 0: p.placeholder
                else: "<" & p.name & ">"
        let quoted = if shell == csdSh: quoteSh(v) else: quotePwsh(v)
        if p.afterSeparator:
          afterSepTokens.add quoted
        else:
          posTokens.add quoted
      elif p.required:
        let ph = if p.placeholder.len > 0: p.placeholder else: "<" & p.name & ">"
        if p.afterSeparator: afterSepTokens.add ph
        else: posTokens.add ph

  var cmdParts: seq[string] = @[baseCmd]
  cmdParts.add flagTokens
  cmdParts.add posTokens
  if afterSepTokens.len > 0:
    cmdParts.add "--"
    cmdParts.add afterSepTokens
  let coreCmd = cmdParts.join(" ")

  if envPairs.len == 0:
    result.commandText = coreCmd
  elif shell == csdSh:
    var envPrefix: seq[string] = @[]
    for (k, v) in envPairs:
      envPrefix.add k & "=" & quoteSh(v)
    result.commandText = envPrefix.join(" ") & " " & coreCmd
  else:
    # Scoped PowerShell env block so pasted commands never leak $env:*!
    var sets: seq[string] = @[]
    var removes: seq[string] = @[]
    for (k, v) in envPairs:
      sets.add "$env:" & k & " = " & quotePwsh(v)
      removes.add "Remove-Item Env:" & k & " -ErrorAction SilentlyContinue"
    result.commandText =
      "try { " & sets.join("; ") & "; " & coreCmd &
      " } finally { " & removes.join("; ") & " }"

# --- Constructor & Pure Reducers ------------------------------------------

proc shellFromString(s: string): CliShellDialect =
  if s == "pwsh": csdPwsh else: csdSh

proc shellToString*(s: CliShellDialect): string =
  case s
  of csdSh: "sh"
  of csdPwsh: "pwsh"

proc newCliReferenceVM*(ingest: CliSpecIngest;
                        storageGet: CliStorageGet = nil;
                        storageSet: CliStorageSet = nil;
                        scheduleReset: CliScheduleReset = nil): CliReferenceVM =
  let initShell =
    if not storageGet.isNil: shellFromString(storageGet(cliShellStorageKey))
    else: csdSh
  result = CliReferenceVM(
    spec: ingest.spec,
    errors: ingest.errors,
    activeCommandPath: createSignal(newSeq[string]()),
    flagQuery: createSignal(""),
    flagFilterScope: createSignal(cfsAll),
    showInternal: createSignal(false),
    showSecondary: createSignal(false),
    selectedShell: createSignal(initShell),
    builderValues: createSignal(initTable[string, CliBuilderValue]()),
    activeExampleOutputs: createSignal(initTable[string, CliOutputMode]()),
    copiedId: createSignal(""),
    storageGet: storageGet,
    storageSet: storageSet,
    scheduleReset: scheduleReset)

  let vm = result
  result.commandTree = createMemo(proc(): seq[CliTreeNode] =
    var reg = newAnchorIdRegistry()
    buildCommandTreeRec(vm.spec.root, reg, 0, vm.activeCommandPath.val,
      vm.showInternal.val, vm.showSecondary.val, result)
  )
  result.visibleCommands = createMemo(proc(): seq[CliCommandViewModel] =
    var reg = newAnchorIdRegistry()
    let qLower = vm.flagQuery.val.strip().toLowerAscii()
    buildVisibleCommandsRec(vm.spec.program, vm.spec.defaultExitCodes,
      vm.spec.root, reg, 0, qLower, vm.flagFilterScope.val,
      vm.showInternal.val, vm.showSecondary.val, result)
  )

proc setShell*(vm: CliReferenceVM; dialect: CliShellDialect) =
  vm.selectedShell.val = dialect
  if not vm.storageSet.isNil:
    vm.storageSet(cliShellStorageKey, shellToString(dialect))

proc setFlagBuilder*(vm: CliReferenceVM; cmdAnchor, paramName: string;
                     val: CliBuilderValue) =
  var next = vm.builderValues.val
  let k = builderKey(cmdAnchor, paramName)
  if val.enabled:
    next[k] = val
  else:
    next.del(k)
  vm.builderValues.val = next

proc toggleFlagBuilder*(vm: CliReferenceVM; cmdAnchor, paramName: string) =
  let k = builderKey(cmdAnchor, paramName)
  var cur = vm.builderValues.val.getOrDefault(k, CliBuilderValue())
  cur.enabled = not cur.enabled
  if cur.enabled and cur.count == 0: cur.count = 1
  setFlagBuilder(vm, cmdAnchor, paramName, cur)

proc resetCommandBuilder*(vm: CliReferenceVM; cmdAnchor: string) =
  var next = initTable[string, CliBuilderValue]()
  let prefix = cmdAnchor & ":"
  for k, v in vm.builderValues.val:
    if not k.startsWith(prefix):
      next[k] = v
  vm.builderValues.val = next

proc resolveConflict*(vm: CliReferenceVM; cmdAnchor, keepParam: string) =
  ## One-click pure reducer that disables every active parameter colliding
  ## with `keepParam` (or enables missing required peers for `keepParam`).
  var reg = newAnchorIdRegistry()
  let (found, cmd) = findCommandByAnchor(vm.spec.root, reg, cmdAnchor)
  if not found: return
  var keepSpec: CliParamSpec
  var hasKeep = false
  for p in cmd.params:
    if p.name == keepParam:
      keepSpec = p
      hasKeep = true
      break
  if not hasKeep: return

  var next = vm.builderValues.val
  for p in cmd.params:
    if p.name == keepParam: continue
    let sameExcl = keepSpec.exclusiveGroup.len > 0 and p.exclusiveGroup == keepSpec.exclusiveGroup
    let directConflict = (p.name in keepSpec.conflictsWith) or (keepParam in p.conflictsWith)
    if sameExcl or directConflict:
      next.del(builderKey(cmdAnchor, p.name))
  for reqPeer in keepSpec.requiresParams:
    let rk = builderKey(cmdAnchor, reqPeer)
    if not next.hasKey(rk):
      next[rk] = CliBuilderValue(enabled: true, count: 1)
  vm.builderValues.val = next

proc setExampleOutputMode*(vm: CliReferenceVM; exampleKey: string; mode: CliOutputMode) =
  var next = vm.activeExampleOutputs.val
  next[exampleKey] = mode
  vm.activeExampleOutputs.val = next

proc markCopied*(vm: CliReferenceVM; id: string) =
  vm.copiedId.val = id
  if not vm.scheduleReset.isNil:
    let capturedId = id
    vm.scheduleReset(cliCopyResetMs, proc() =
      if vm.copiedId.val == capturedId:
        vm.copiedId.val = ""
    )
