// Checks the names the iOS app and page-pool-visits.js call in the pages
// match what the pool's page scripts define.
// Run with: node --test Tests/js/

import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8")
const RESOURCES = "../../Sources/HotwirePagePool/Resources/"
const script = (name) => read(`${RESOURCES}${name}`)

function page() {
  const window = new EventTarget()
  const document = new EventTarget()
  document.querySelector = () => null
  document.querySelectorAll = () => []
  document.body = { querySelectorAll: () => [] }
  document.documentElement = { hasAttribute: () => false, removeAttribute: () => {} }
  document.hidden = false
  Object.assign(window, {
    window,
    document,
    URL,
    location: new URL("https://app.example.com/app/leave"),
    navigator: { onLine: true },
    history: { back: () => {} },
    localStorage: { getItem: () => null, setItem: () => {} },
    webkit: { messageHandlers: { pagePool: { postMessage: () => {} } } },
  })
  vm.createContext(window)
  for (const name of ["page-pool-bridge.js", "page-pool.js", "page-pool-navigation.js"]) vm.runInContext(script(name), window)
  return window
}

test("every page function the app and page-pool-visits.js call by name is one the pool's scripts define", () => {
  const window = page()
  const app = read("../../Sources/HotwirePagePool/Page/PageScripts.swift")
  const visits = script("page-pool-visits.js")
  // A name the app sets, such as a flag, isn't a function it calls.
  const named = (source, set) => [...source.matchAll(/window\.(__(?:pagePool\w+|resetInPageSteps))\b(\s*=(?!=))?/g)]
    .filter((match) => Boolean(match[2]) === set).map((match) => match[1])
  const calledIn = (source) => named(source, false).filter((name) => !named(source, true).includes(name))
  const names = new Set([app, visits].flatMap(calledIn))
  const flags = new Set(named(app, true))

  // iOS never hands a back to the page's own history (see page-pool-bridge.js), so it never calls __pagePoolHistoryBack.
  assert.deepEqual([...names].sort(), ["__pagePoolLeaving", "__pagePoolReloadTurnedDown", "__pagePoolShown", "__pagePoolSkipViewTransitions", "__pagePoolVisit", "__pagePoolVisitFailed", "__resetInPageSteps"])
  for (const name of names) assert.equal(typeof window[name], "function", `${name} is called but not defined`)

  // The app's own origin is read by page-pool-bridge.js, iOS's half of window.PagePool.
  const scripts = ["page-pool.js", "page-pool-bridge.js"].map(script)
  assert.deepEqual([...flags].sort(), ["__pagePoolAppOrigin", "__pagePoolLoadingAhead"])
  for (const flag of flags) assert.ok(scripts.some((source) => source.includes(`window.${flag}`)), `${flag} is set by the app but never read by the page`)
})

test("every script the app adds to a page is in the package", () => {
  const setup = read("../../Sources/HotwirePagePool/Page/PageWebViewSetup.swift")
  const added = [...setup.matchAll(/\("([\w-]+)", \.atDocument\w+\)/g)].map((match) => match[1])

  assert.deepEqual(added, ["page-pool-bridge", "page-pool", "page-pool-navigation", "page-pool-visits"])
  for (const name of added) assert.ok(script(`${name}.js`).length > 0, `${name}.js is empty`)
})
