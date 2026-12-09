## The two static builds the suites over built HTML read, shared by the C
## program that builds them (`tests/docs/build_hydration_sites.nim`) and the
## JS suites that run a browser client over them
## (`tests/docs/test_hydration_over_built_site.nim`,
## `tests/docs/test_docs_client_over_built_site.nim`), so a client mounts
## with exactly the configuration the server rendered the pages with.
##
## Both builds are of `tests/fixtures/mini-site/`, the content the SPA client
## (`src/main_web.nim`) embeds, and both turn on every optional chrome hook
## of `DocsConfig` (logo and logo link, header links, title in the content
## with its "Last updated" line, sidebar links and theme toggle, need-help
## block, footer HTML), so the pages carry every element a client must
## render as the server does:
##
## - `root`: served at the domain root;
## - `docs`: served under the base path `/docs` of a larger host site
##   (`mountedUnderHost`), so the docs URLs get the base path while the
##   host's links (logo link, header link, footer link) keep theirs.

import ../../../src/core/config

const
  hydrationSiteVariants* = ["root", "docs"]
    ## The builds, by the name of the directory each is written to.
  hydrationDocsBase* = "/docs"
    ## The base path of the `docs` build.
  hydrationHostLinkHrefs* = ["/", "/pricing", "/about"]
    ## The root-relative URLs of the host's own pages the builds link: the
    ## logo link, the header link and the footer link, in page order. Host
    ## links of the `docs` build; plain root-relative links of the `root` one.

proc hydrationSiteConfig*(variant: string): DocsConfig =
  ## The configuration the build named `variant` is rendered with.
  result = docsConfig()
  result.siteLogo = "/assets/logo.svg"
  result.logoHref = hydrationHostLinkHrefs[0]
  result.headerLinks = @[(label: "Pricing", href: hydrationHostLinkHrefs[1])]
  result.footerHtml = "Part of <a href=\"" & hydrationHostLinkHrefs[2] &
    "\">Example</a> &amp; friends."
  result.pageTitleInContent = true
  result.lastUpdated = "2026-12-01"
  result.showLastUpdated = true
  result.sidebarLinks = @[(label: "Source", href: "https://example.com/source",
                           icon: "/assets/source.svg")]
  result.sidebarThemeToggle = true
  result.needHelp = (heading: "Need some help?",
                     links: @[(label: "Support", href: "/getting-started/",
                               icon: "/assets/help.svg")])
  if variant == "docs":
    result.basePath = hydrationDocsBase
    result.baseUrl = "https://example.com" & hydrationDocsBase
    result.mountedUnderHost = true
