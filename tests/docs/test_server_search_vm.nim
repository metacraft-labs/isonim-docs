## Tier 1 (ViewModel) suite for server-mode search -- dual-target: both
## `nim c -r` and `nim js -r` must pass.
##
## Proves `src/core/server_search_vm.nim`, the client side of server-mode
## search, on fake time:
##
##  * the results shown answer the query typed last: an earlier query's
##    answer that arrives after a newer one's is never shown, and the
##    results hook hears only the current query;
##  * clearing (the overlay closed) drops the request in flight, and a late
##    answer shows nothing;
##  * disposing the ViewModel drops a request that is waiting out the
##    debounce (it is never sent) and an answer still on the wire;
##  * a failed request shows `failed` with its message, and the next
##    keystroke recovers;
##  * a keystroke that leaves the query unchanged sends nothing again.
##
## The debounce itself (a burst sends one request, the last; the interval
## from the config, clamped at 0) is asserted synchronously in
## `test_server_search.nim`, because sending a request needs no future.
##
## Answers travel through platform futures. On JS a future's callbacks run
## on a microtask, which a synchronous `unittest` case cannot wait for, so
## every case here is an asynchronous scenario that advances fake time one
## millisecond at a time and lets the microtasks run in between
## (`stepAsync`). Each scenario prints its own `[OK]` / `[FAILED]` line, and
## the process fails unless every scenario reported success, so a scenario
## that never finishes cannot pass by saying nothing.
##
## MOCK POLICY (every mock justified here). One recording transport,
## `Wire`, stands in for the browser's `fetch`: it records every URL sent
## and keeps each request's callbacks, so the test answers (or fails) a
## request when it chooses, in any order. That is the point of each case,
## an answer arriving after its query was replaced, cleared or disposed,
## and a real network cannot be made to do that on cue. The ViewModel, the
## async value, its signals and owners, the timers (nim-everywhere on a
## `FakeAsyncContext`) and the futures are the real ones.

import std/[options, strutils]

import nim_everywhere
import nim_everywhere/async_compat
import isonim/core/owner

import ../../src/core/search_vm
import ../../src/core/server_search
import ../../src/core/server_search_vm

type
  Request = object
    url: string
    onText: proc(text: string) {.closure.}
    onError: proc(message: string) {.closure.}

  Wire = ref object
    ## The recording transport (see MOCK POLICY).
    sent: seq[Request]

proc transport(w: Wire): SearchTransport =
  result = proc(url: string; onText: proc(text: string) {.closure.};
                onError: proc(message: string) {.closure.}) =
    w.sent.add Request(url: url, onText: onText, onError: onError)

proc urls(w: Wire): seq[string] =
  for r in w.sent: result.add r.url

const endpoint = "/api/search"
const debounce = 200

proc cfg(): ServerSearchConfig =
  ServerSearchConfig(mode: smServerApi, endpoint: endpoint, debounceMs: debounce)

proc urlFor(q: string): string = buildSearchRequestUrl(endpoint, q)

proc hit(path: string): string =
  ## The endpoint's JSON for one result at `path`.
  searchResultsToJson(@[SearchResult(routePath: path, title: path, score: 1)])

proc paths(results: seq[SearchResult]): seq[string] =
  for r in results: result.add r.routePath

# --- scenario plumbing ------------------------------------------------------

type Scenario = ref object
  name: string
  failures: seq[string]

proc expect(s: Scenario; ok: bool; what: string) =
  if not ok: s.failures.add what

proc report(s: Scenario): bool =
  if s.failures.len == 0:
    echo "  [OK] ", s.name
  else:
    echo "  [FAILED] ", s.name
    for f in s.failures: echo "    Check failed: ", f
  s.failures.len == 0

proc step(ctx: FakeAsyncContext; ms: int) =
  ## Advances fake time one millisecond at a time, firing the timers due
  ## and delivering the future callbacks they queue.
  for _ in 0 ..< ms:
    ctx.advance(1)
    ctx.runPending()
    drainPlatformCallbacks()
    ctx.runPending()

when defined(js):
  proc microtaskTurn(): Future[void] =
    ## An already-resolved promise: awaiting it lets the promise callbacks
    ## queued before it run first.
    newPromise(proc(resolve: proc()) = resolve())

  proc stepAsync(ctx: FakeAsyncContext; ms: int) {.async.} =
    ## `step` for promise futures: after each millisecond, awaits so the
    ## callbacks of the promises settled in it run.
    for _ in 0 ..< ms:
      ctx.advance(1)
      ctx.runPending()
      drainPlatformCallbacks()
      for _ in 0 ..< 4:
        await microtaskTurn()
      drainPlatformCallbacks()
      ctx.runPending()
else:
  proc stepAsync(ctx: FakeAsyncContext; ms: int) {.async.} =
    ## On C a future's callbacks run at the next poll, which `step` does.
    ctx.step(ms)

# --- scenarios --------------------------------------------------------------

proc latestQueryWins(s: Scenario) {.async.} =
  let ctx = newFakeAsyncContext()
  ctx.install()
  defer: ctx.uninstall()
  let w = Wire()
  var heard: seq[string]
  let vm = newServerSearchViewModel(cfg(), w.transport,
    onResults = proc(q: string; results: seq[SearchResult]) =
      heard.add q & "=" & results.paths.join(","))
  vm.search("sig")
  await ctx.stepAsync(debounce)
  vm.search("signals")
  await ctx.stepAsync(debounce)
  s.expect(w.urls == @[urlFor("sig"), urlFor("signals")],
    "both settled queries were sent: " & $w.urls)
  s.expect(vm.results.loading, "waiting for the first answer: " & $vm.results.status)
  # The newer query answers first, then the older one, late.
  w.sent[1].onText(hit("/signals"))
  await ctx.stepAsync(5)
  s.expect(vm.results.ready, "ready on the current answer: " & $vm.results.status)
  s.expect(vm.results.value.paths == @["/signals"],
    "the current query's results: " & $vm.results.value.paths)
  w.sent[0].onText(hit("/sig"))
  await ctx.stepAsync(5)
  s.expect(vm.results.value.paths == @["/signals"],
    "a late answer to the replaced query is not shown: " & $vm.results.value.paths)
  s.expect(heard == @["signals=/signals"], "the hook heard the current query only: " & $heard)
  vm.dispose()

proc clearDropsLateAnswer(s: Scenario) {.async.} =
  let ctx = newFakeAsyncContext()
  ctx.install()
  defer: ctx.uninstall()
  let w = Wire()
  var heard: seq[string]
  let vm = newServerSearchViewModel(cfg(), w.transport,
    onResults = proc(q: string; results: seq[SearchResult]) = heard.add q)
  vm.search("effects")
  await ctx.stepAsync(debounce)
  s.expect(w.sent.len == 1, "the query was sent: " & $w.urls)
  vm.clear()
  s.expect(vm.results.status == AsyncStatus.idle, "idle once cleared: " & $vm.results.status)
  if w.sent.len == 1: w.sent[0].onText(hit("/effects"))
  await ctx.stepAsync(5)
  s.expect(vm.results.status == AsyncStatus.idle, "still idle after the late answer: " & $vm.results.status)
  s.expect(vm.results.value.len == 0, "nothing shown: " & $vm.results.value.paths)
  s.expect(heard.len == 0, "the hook heard nothing: " & $heard)
  # A query typed while one waits out the debounce, then cleared: never sent.
  vm.search("eff")
  await ctx.stepAsync(debounce div 2)
  vm.clear()
  await ctx.stepAsync(debounce)
  s.expect(w.sent.len == 1, "a cleared query waiting out the debounce is not sent: " & $w.urls)
  vm.dispose()

proc disposeDropsEverything(s: Scenario) {.async.} =
  let ctx = newFakeAsyncContext()
  ctx.install()
  defer: ctx.uninstall()
  let w = Wire()
  var heard: seq[string]
  var disposeOwner: proc()
  var vm: ServerSearchViewModel
  # Created under an owner, as the mount creates it: disposing the owner
  # ends the ViewModel.
  createRoot proc(d: proc()) =
    disposeOwner = d
    vm = newServerSearchViewModel(cfg(), w.transport,
      onResults = proc(q: string; results: seq[SearchResult]) = heard.add q)
  vm.search("owner")
  await ctx.stepAsync(debounce)
  s.expect(w.sent.len == 1, "sent before the dispose: " & $w.urls)
  vm.search("owned")            # waits out the debounce
  await ctx.stepAsync(debounce div 2)
  disposeOwner()
  s.expect(vm.isDisposed, "the ViewModel ends with its owner")
  await ctx.stepAsync(debounce)
  s.expect(w.sent.len == 1, "the waiting query is never sent: " & $w.urls)
  if w.sent.len == 1: w.sent[0].onText(hit("/owner"))
  await ctx.stepAsync(5)
  s.expect(heard.len == 0, "a late answer after dispose writes nothing: " & $heard)

proc failureThenRecovery(s: Scenario) {.async.} =
  let ctx = newFakeAsyncContext()
  ctx.install()
  defer: ctx.uninstall()
  let w = Wire()
  let vm = newServerSearchViewModel(cfg(), w.transport)
  vm.search("down")
  await ctx.stepAsync(debounce)
  if w.sent.len == 1: w.sent[0].onError("503 Service Unavailable")
  await ctx.stepAsync(5)
  s.expect(vm.results.status == AsyncStatus.failed, "failed: " & $vm.results.status)
  s.expect(vm.results.error == "503 Service Unavailable", "the message: " & vm.results.error)
  vm.search("up")
  await ctx.stepAsync(debounce)
  s.expect(w.sent.len == 2, "the next keystroke is sent: " & $w.urls)
  if w.sent.len == 2: w.sent[1].onText(hit("/up"))
  await ctx.stepAsync(5)
  s.expect(vm.results.ready and vm.results.value.paths == @["/up"],
    "recovered: " & $vm.results.status & " " & $vm.results.value.paths)
  vm.dispose()

proc unchangedQueryAsksNothing(s: Scenario) {.async.} =
  let ctx = newFakeAsyncContext()
  ctx.install()
  defer: ctx.uninstall()
  let w = Wire()
  let vm = newServerSearchViewModel(cfg(), w.transport)
  vm.search("nim")
  await ctx.stepAsync(debounce)
  if w.sent.len == 1: w.sent[0].onText(hit("/nim"))
  await ctx.stepAsync(5)
  vm.search("nim")              # e.g. a key that does not change the text
  await ctx.stepAsync(debounce)
  s.expect(w.sent.len == 1, "the same query is not sent again: " & $w.urls)
  s.expect(vm.results.ready and vm.results.value.paths == @["/nim"],
    "its results stay shown: " & $vm.results.value.paths)
  vm.dispose()

# --- runner -----------------------------------------------------------------

when defined(js):
  {.emit: "process.exitCode = 1;".}

proc main() {.async.} =
  var ok = true
  proc run(name: string; body: proc(s: Scenario): Future[void]) {.async.} =
    let s = Scenario(name: name)
    await body(s)
    if not s.report(): ok = false
  echo "[Suite] server search ViewModel (Tier 1, dual-target, fake time)"
  await run("the results answer the query typed last; a late answer to a replaced query is not shown",
    proc(s: Scenario): Future[void] = latestQueryWins(s))
  await run("clearing drops the request in flight and one waiting out the debounce",
    proc(s: Scenario): Future[void] = clearDropsLateAnswer(s))
  await run("disposing the owner drops a waiting request and a late answer",
    proc(s: Scenario): Future[void] = disposeDropsEverything(s))
  await run("a failed request shows failed, and the next keystroke recovers",
    proc(s: Scenario): Future[void] = failureThenRecovery(s))
  await run("a keystroke that leaves the query unchanged sends nothing",
    proc(s: Scenario): Future[void] = unchangedQueryAsksNothing(s))
  when defined(js):
    if ok:
      {.emit: "process.exitCode = 0;".}
  else:
    if not ok: quit(1)

when defined(js):
  discard main()
else:
  waitFor main()
