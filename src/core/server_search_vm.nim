## isonim-docs Layer 3 — the ViewModel of server-mode search.
##
## With `config.DocsConfig.search.mode` set to `smServerApi`, every query
## the reader types is sent to the search endpoint, debounced, and the
## endpoint's already-ranked results are shown (see `server_search` for the
## endpoint, the wire format and the backends). This ViewModel holds that
## client side: the query the reader typed is its question, and the
## results are an `AsyncValue` (`isonim/services/async_value`) answering it
## through the injected `SearchTransport`.
##
## What the async value does, so this module keeps no bookkeeping of its
## own:
##
## - *Debounce.* A question's call waits `debounceMs` on a timer before it
##   sends its request. A keystroke that changes the query replaces the
##   question, which stops the old call: its timer is cancelled, so a burst
##   of keystrokes sends one request, the last one's.
## - *Stale answers.* A request already sent for a replaced query may still
##   answer, and answers can arrive out of order. The old call's callbacks
##   are dropped once it is replaced, so the results shown always answer
##   the query the reader typed last.
## - *Clearing.* `clear` (the overlay closed) asks nothing: the call in
##   flight stops the same way, and a late answer shows nothing.
## - *Ownership.* The ViewModel is created in a reactive root under the
##   current owner (`withViewModel`), so it ends when that owner is
##   disposed; `dispose` ends it earlier. An answer that arrives later
##   writes nothing.
##
## `results.status`, `results.error` and `results.inFlight` say whether the
## results are loading, failed or being refreshed, for a View that shows it.
##
## Time comes from nim-everywhere (`scheduleAt`), so tests drive the
## debounce with a `FakeAsyncContext`; the network is the injected
## transport. No platform imports: the JS mount supplies a `fetch`
## transport, and tests a recording one.

import std/options

import isonim/core/signals
import isonim/viewmodel
import isonim/services/[async_value, callbacks]
import nim_everywhere/time

import ./search_vm
import ./server_search

export async_value, viewmodel

type
  SearchTransport* = proc(url: string; onText: proc(text: string) {.closure.};
                          onError: proc(message: string) {.closure.}) {.closure.}
    ## Sends one GET request for `url` and reports its response body to
    ## `onText`, or why it failed to `onError`. Exactly one of the two is
    ## called at most once. The JS mount's transport is `fetch`.

  ServerSearchViewModel* = ref object of ViewModel
    ## The client side of server-mode search (see the module
    ## documentation).
    endpoint*: string
      ## The search endpoint the requests go to.
    debounceMs*: int
      ## How long a query must stay unchanged before its request is sent
      ## (never negative).
    query: Signal[Option[string]]
      ## The question: the query the reader typed, `none` while nothing is
      ## asked (before the first keystroke, and after `clear`).
    results*: AsyncValue[seq[SearchResult]]
      ## The endpoint's ranked results for the query typed last; held while
      ## the next query is in flight.

proc newServerSearchViewModel*(config: ServerSearchConfig;
    transport: SearchTransport;
    onResults: proc(query: string; results: seq[SearchResult]) = nil):
    ServerSearchViewModel =
  ## A ViewModel that sends the queries it is given to `config.endpoint`
  ## through `transport`, `config.debounceMs` after the last keystroke
  ## (a negative interval counts as 0). `onResults` is called with the
  ## query and its results when the answer to the query typed last
  ## arrives, in the same propagation that makes `results` ready; it is
  ## never called for a replaced query or after `clear` or `dispose`.
  let endpoint = config.endpoint
  let debounceMs = max(0, config.debounceMs)
  # The hook hears the question as asked (an `Option`, always `some` for
  # an answer); `onResults` takes the query itself.
  var answered: proc(q: Option[string]; results: seq[SearchResult]) = nil
  if onResults != nil:
    answered = proc(q: Option[string]; results: seq[SearchResult]) =
      onResults(q.get, results)
  withViewModel(proc(dispose: proc()): ServerSearchViewModel =
    let query = createSignal(none(string))
    let results = createAsyncFromCallback(
      proc(): Option[string] = query.val,
      proc(q: Option[string]; sink: AnswerSink[seq[SearchResult]]): Uninstall =
        # One flight per query: wait out the debounce, then send. Both the
        # timer and the transport's callbacks go through `sink.wrap`, so
        # once the query is replaced, cleared or disposed none of them
        # reaches the sink; cancelling the timer also keeps a replaced
        # query from sending its request at all. `q` is the question as
        # asked, an `Option` that is always `some` here (`none` asks
        # nothing).
        let url = buildSearchRequestUrl(endpoint, q.get)
        let timer = scheduleAt(debounceMs, sink.wrap(proc() =
          transport(url,
            sink.wrap(proc(text: string) =
              sink.answer(parseSearchResultsJson(text))),
            sink.wrap(proc(message: string) = sink.fail(message)))))
        result = proc() = cancelTimer(timer),
      onDone = answered)
    ServerSearchViewModel(endpoint: endpoint, debounceMs: debounceMs,
      query: query, results: results))

proc search*(vm: ServerSearchViewModel; text: string) =
  ## The reader typed: `text` is the query now. A query equal to the one
  ## asked last asks nothing again.
  vm.query.val = some(text)

proc clear*(vm: ServerSearchViewModel) =
  ## Nothing is asked any more (the overlay closed): the request waiting or
  ## in flight is dropped, and `results` goes `idle`.
  vm.query.val = none(string)
