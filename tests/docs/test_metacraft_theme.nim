## Tier 1 + Tier 2 dual-target suite for the Metacraft docs DTCG theme
## (aligned with codetracer-design-system/docs/codetracer-docs.tokens.json),
## automated WCAG 2.1 AA/AAA contrast gate, 3-state `ThemePreference`,
## `Density` tokens, and light-default + dark-mode CSS scoping (`nim c -r` & `nim js -r`).

import std/[unittest, strutils]
import ../../src/core/theme_vm
import ../../src/core/metacraft_theme
import ../../src/components/theme_toggle

suite "Metacraft DTCG theme & WCAG 2.1 contrast gate (Tier 1, dual-target)":
  test "metacraft DTCG token layer defaults to canonical warm parchment light and slate dark":
    let css = metacraftTokensCss()
    check css.contains("@font-face")
    check css.contains("Geist-Variable.woff2")
    check not css.contains("Plus Jakarta Sans")
    check not css.contains("Space Grotesk")
    check css.contains("--docs-bg: #f0eeea;")
    check css.contains("--docs-bg: #161719;")
    check css.contains("--docs-bg-raised: #E7E5E1;")
    check css.contains("--docs-bg-raised: #31343a;")
    check css.contains("--docs-sidebar-width: 20rem;")
    check css.contains("--docs-max-content-width: 50rem;")
    check css.contains("[data-theme=\"dark\"]")
    check css.contains("[data-density=\"compact\"]")
    check css.contains("[data-density=\"spacious\"]")

  test "opt-in dark-primary mode still emits scoped :root[data-theme=...] blocks":
    let css = metacraftTokensCss(defaultMode = thDark)
    check css.contains("color-scheme: dark;")
    check css.contains("color-scheme: light;")
    check css.contains(":root[data-theme=\"light\"]")
    check css.contains(":root[data-theme=\"dark\"]")

  test "automated WCAG 2.1 contrast audit passes 100% of dark and light token pairs":
    let failures = verifyMetacraftContrast()
    check failures.len == 0

  test "3-state ThemePreference & Density reducers resolve deterministically":
    check resolveThemePreference(tpSystem, prefersDark = true) == thDark
    check resolveThemePreference(tpSystem, prefersDark = false) == thLight
    check resolveThemePreference(tpSystem, prefersDark = false, defaultTheme = thDark) == thDark
    check resolveThemePreference(tpSystem, prefersDark = false, prefersLight = true, defaultTheme = thDark) == thLight
    check resolveThemePreference(tpLight, prefersDark = true) == thLight
    check resolveThemePreference(tpDark, prefersDark = false) == thDark
    check preferenceFromString("system") == tpSystem
    check preferenceFromString("dark") == tpDark
    check preferenceFromString("light") == tpLight
    check densityFromString("compact") == dnCompact
    check densityFromString("spacious") == dnSpacious
    check densityFromString("unknown") == dnComfortable
    check densityToString(dnCompact) == "compact"

  test "dark-primary themeBootstrapScriptBody restores dark default and density":
    let script = themeBootstrapScriptBody(defaultTheme = thDark, restoreDensity = true)
    check script.contains("prefers-color-scheme: light")
    check script.contains(densityStorageKey)
    check script.contains(densityAttrName)
