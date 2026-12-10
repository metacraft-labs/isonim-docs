## isonim-docs base-path support for project-subpath hosting.
##
## GitHub *project* Pages (and any deploy that serves a site under a URL prefix
## such as `https://<org>.github.io/<repo>/`) host the site below the domain
## root. The SSG otherwise emits every internal link, asset, stylesheet and
## search-index URL as ROOT-RELATIVE (`/assets/style.css`, `/getting-started`),
## which resolves against the domain root and 404s under a subpath.
##
## `DocsConfig.basePath` closes that gap. Left empty (the framework default) the
## build is byte-identical to before -- root hosting is unaffected. When set to
## e.g. `/isonim-docs`, `buildSite` prefixes every internal root-relative URL it
## emits (page `href`/`src`/`data-search-index-url`, stylesheet `url(...)`, and
## the search index's `routePath`s) with that prefix, so the published site
## resolves correctly under the subpath. Absolute (`https://…`), protocol-
## relative (`//…`) and fragment (`#…`) URLs are never touched, and the absolute
## canonical/sitemap URLs already carry the subpath via `baseUrl`.
##
## A site mounted under a host site (`DocsConfig.mountedUnderHost`) shows links
## that belong to the host: the logo link, the header links and the links in
## `footerHtml`. Their URLs are the host's, so the page renderer marks each of
## those `<a>` elements with `hostLinkAttr`, and `applyBasePathHtml` leaves the
## URLs of a marked element as written (see `markHostLinks`).

import std/strutils

proc normalizeBasePath*(basePath: string): string =
  ## Canonicalize a configured base path: `""` stays `""` (root hosting);
  ## otherwise exactly one leading slash and no trailing slash, so
  ## `"isonim-docs"`, `"/isonim-docs"` and `"/isonim-docs/"` all yield
  ## `"/isonim-docs"`.
  let b = basePath.strip().strip(chars = {'/'})
  if b.len == 0: "" else: "/" & b

const
  hostLinkAttr* = "data-docs-host-link"
    ## The attribute that marks an `<a>` element as a link of the host site a
    ## mounted docs site is shown in (`DocsConfig.mountedUnderHost`): the
    ## base-path pass (`applyBasePathHtml`) leaves its URL as written.

proc isAttrNameChar(c: char): bool =
  ## Whether `c` can continue an HTML attribute name, so that a match of
  ## `hostLinkAttr` followed by it is a longer, different attribute. See
  ## https://html.spec.whatwg.org/multipage/syntax.html#attributes-2
  c notin {' ', '\t', '\n', '\r', '\f', '/', '>', '='}

proc tagHasHostLinkAttr(s: string; pos: int): bool =
  ## Whether `pos` lies inside a start tag that carries `hostLinkAttr` as an
  ## attribute: the tag runs from the last `<` before `pos` to the first `>`
  ## after it, and no `>` may stand between that `<` and `pos` (else `pos` is
  ## in text, after the tag). The attribute must be preceded by whitespace
  ## and not continue into a longer name. Values the framework emits are
  ## escaped (`escapeAttr`), so `<` and `>` do not occur inside them.
  let start = s.rfind('<', last = pos)
  if start < 0: return false
  let close = s.find('>', start)
  if close >= 0 and close < pos: return false
  var stop = s.find('>', pos)
  if stop < 0: stop = s.len
  var k = s.find(hostLinkAttr, start)
  while k >= 0 and k < stop:
    let after = k + hostLinkAttr.len
    if s[k - 1] in Whitespace and (after >= s.len or not isAttrNameChar(s[after])):
      return true
    k = s.find(hostLinkAttr, k + 1)
  false

proc markHostLinks*(html: string): string =
  ## `html` (a trusted raw HTML fragment of the site's configuration, such as
  ## `DocsConfig.footerHtml`) with every `<a>` element marked by
  ## `hostLinkAttr`, so the base-path pass keeps the URLs of its links as
  ## written. Only `<a` followed by whitespace, `>` or `/` starts an `<a>`
  ## element (case-insensitively); `<abbr>`, `<area>` and the like are left
  ## alone.
  result = newStringOfCap(html.len + 32)
  var i = 0
  while i < html.len:
    if html[i] == '<' and i + 1 < html.len and html[i + 1] in {'a', 'A'} and
        (i + 2 >= html.len or html[i + 2] in Whitespace + {'>', '/'}):
      result.add html[i .. i + 1]
      result.add ' '
      result.add hostLinkAttr
      i += 2
    else:
      result.add html[i]
      inc i

proc prefixRootRelativeUrls*(s, base: string; markers: openArray[string];
                             keepHostLinks = false): string =
  ## After each `markers` occurrence, insert `base` before a ROOT-RELATIVE URL
  ## value (one that starts `/x`, but NOT protocol-relative `//x`). Absolute,
  ## fragment and already-relative values are left untouched. `base` must be
  ## normalized (leading slash, no trailing). An empty `base` is a no-op.
  ## With `keepHostLinks` (HTML only), a URL attribute of a start tag that
  ## carries `hostLinkAttr` is left untouched too.
  if base.len == 0: return s
  result = newStringOfCap(s.len + s.len div 8)
  var i = 0
  while i < s.len:
    var hit = false
    for m in markers:
      if s.continuesWith(m, i):
        let j = i + m.len
        # Root-relative iff the value begins with a single '/'. `j+1 == len`
        # (value is exactly "/") still counts; "//" (protocol-relative) does not.
        if j < s.len and s[j] == '/' and (j + 1 >= s.len or s[j + 1] != '/') and
            not (keepHostLinks and tagHasHostLinkAttr(s, i)):
          result.add m
          result.add base          # continue scanning from the '/', now after `base`
          i = j
          hit = true
          break
    if not hit:
      result.add s[i]
      inc i

const
  htmlUrlMarkers* = ["href=\"", "src=\"", "data-search-index-url=\""]
    ## The root-relative URL-bearing attributes the framework emits in page HTML.
  cssUrlMarkers* = ["url(\"", "url('", "url("]
    ## `url(...)` references in emitted CSS (fonts/images), quoted or bare.
  searchIndexMarkers* = ["\"routePath\":\""]
    ## The route URLs inside the JSON search index.

proc applyBasePathHtml*(html, base: string): string =
  ## Prefix every root-relative page-HTML URL (`href`/`src`/search-index attr),
  ## except on an element marked as a host link (`hostLinkAttr`), whose URL
  ## belongs to the host site and stays as written.
  prefixRootRelativeUrls(html, base, htmlUrlMarkers, keepHostLinks = true)

proc applyBasePathCss*(css, base: string): string =
  ## Prefix every root-relative `url(...)` in emitted CSS.
  prefixRootRelativeUrls(css, base, cssUrlMarkers)

proc applyBasePathSearchIndex*(json, base: string): string =
  ## Prefix every root-relative `routePath` in the JSON search index.
  prefixRootRelativeUrls(json, base, searchIndexMarkers)
