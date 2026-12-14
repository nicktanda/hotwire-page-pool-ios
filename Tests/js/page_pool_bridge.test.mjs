// Runs page-pool-bridge.js, with page-pool.js and page-pool-navigation.js after
// it, in a stubbed JS context. Run with: node --test Tests/js/

import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8")
const BRIDGE = read("../../Sources/HotwirePagePool/Resources/page-pool-bridge.js")
const POOL = read("../../Sources/HotwirePagePool/Resources/page-pool.js")
const POOL_NAVIGATION = read("../../Sources/HotwirePagePool/Resources/page-pool-navigation.js")
const ORIGIN = "https://app.example.com"
const INBOX = `${ORIGIN}/app/inbox`
const CALENDAR = `${ORIGIN}/app/schedules/me`
const ON_SCREEN = { current: true, pendingLoad: false, switchedOn: true, canGoBack: false, justLeftFor: 0, scope: "/app/" }

function page({ metas = { "session-owner": "owner-a", "page-pool-enabled": "true" }, scripts = [BRIDGE, POOL, POOL_NAVIGATION], appOrigin = ORIGIN } = {}) {
  const window = new EventTarget()
  const document = new EventTarget()
  const posted = []
  const browserBack = []

  document.querySelector = (selector) => {
    const meta = selector.match(/^meta\[name="(.+)"\]$/)
    return meta && meta[1] in metas ? { content: metas[meta[1]] } : null
  }
  document.querySelectorAll = () => []
  document.body = { querySelectorAll: () => [] }
  document.documentElement = { hasAttribute: () => false, removeAttribute: () => {} }
  document.hidden = false
  Object.assign(window, {
    window,
    document,
    URL,
    location: new URL(INBOX),
    navigator: { onLine: true },
    history: { back: () => browserBack.push(true) },
    localStorage: { getItem: () => null, setItem: () => {} },
    __pagePoolAppOrigin: appOrigin,
    webkit: { messageHandlers: { pagePool: { postMessage: (message) => posted.push(JSON.parse(JSON.stringify(message))) } } },
  })

  vm.createContext(window)
  for (const script of scripts) vm.runInContext(script, window)

  return {
    window,
    posted,
    browserBack,
    // What was posted after the document asked for the app's answers as it started.
    afterStart: () => posted.filter((message) => message.action !== "started"),
    pool: window.PagePool,
    state: (next) => window.PagePool.__setState({ ...ON_SCREEN, ...next }),
    sent: (action) => posted.filter((message) => message.action === action),
    actions: () => posted.map((message) => message.action),
    fire: (type, detail) => document.dispatchEvent(Object.assign(new Event(type), { detail })),
    back: () => window.history.back(),
  }
}

const bridgeOnly = (options = {}) => page({ scripts: [BRIDGE], ...options })

// ------------------------------------------------------------ what the page may ask

test("a new document asks the app for its answers as soon as it starts", () => {
  const app = bridgeOnly()

  assert.deepEqual(app.posted, [{ action: "started" }])
})

test("nothing is asked of the app before it has said anything about this page", () => {
  const app = bridgeOnly()

  assert.equal(app.pool.navigate(CALENDAR), false)
  assert.equal(app.pool.back(), false)
  assert.equal(app.pool.cancelLoad(), false)
  assert.deepEqual(app.afterStart(), [])
})

test("the page on screen hands the app its visit", () => {
  const app = bridgeOnly()
  app.state({})

  assert.equal(app.pool.navigate(CALENDAR), true)
  assert.deepEqual(app.sent("navigate"), [{ action: "navigate", url: CALENDAR }])
})

test("a visit to anywhere but the app's own origin stays in the page", () => {
  const app = bridgeOnly()
  app.state({})

  assert.equal(app.pool.navigate("https://evil.example.com/app/inbox"), false)
  assert.equal(app.pool.navigate("http://app.example.com/app/inbox"), false)
  assert.equal(app.pool.navigate("https://app.example.com:8443/app/inbox"), false)
  assert.equal(app.pool.navigate("https://app.example.com.example.com/app/inbox"), false)
  assert.equal(app.pool.navigate("https://other.example.com/app/inbox"), false)
  assert.equal(app.pool.navigate("https://APP.example.com:443/app/inbox"), true)
  assert.equal(app.pool.navigate("/app/overview"), true)
  assert.deepEqual(app.sent("navigate"), [
    { action: "navigate", url: "https://APP.example.com:443/app/inbox" },
    { action: "navigate", url: "/app/overview" },
  ])
})

test("an app that has trusted no origin is handed no visit", () => {
  const app = bridgeOnly({ appOrigin: null })
  app.state({})

  assert.equal(app.pool.navigate(CALENDAR), false)
  assert.equal(app.pool.pageInvalidated(CALENDAR), false)
  assert.deepEqual(app.afterStart(), [])
})

test("an app on a port of its own is handed visits on that port only", () => {
  const app = bridgeOnly({ appOrigin: "http://localhost:3000" })
  app.state({})

  assert.equal(app.pool.navigate("http://localhost:3000/app/inbox"), true)
  assert.equal(app.pool.navigate("http://localhost/app/inbox"), false)
  assert.equal(app.pool.navigate("http://localhost:3001/app/inbox"), false)
})

test("a page that just left the screen for a page loading behind still hands the app a tap made on it, for a moment", () => {
  const app = bridgeOnly()
  let now = 1_000_000
  // The bridge only reads the time, so a stand-in clock is enough.
  app.window.Date = { now: () => now }
  app.state({ current: false, justLeftFor: 1000 })

  assert.equal(app.pool.navigate(CALENDAR), true)
  assert.equal(app.pool.back(), true)
  now += 1001
  assert.equal(app.pool.navigate(CALENDAR), false)
  assert.equal(app.pool.back(), false)
  assert.equal(app.sent("navigate").length, 1)
})

test("a page out of sight cannot hand the app a visit", () => {
  const app = bridgeOnly()
  app.state({ current: false })

  assert.equal(app.pool.navigate(CALENDAR), false)
  assert.deepEqual(app.sent("navigate"), [])
})

test("with the pool switched off, visits and back stay in the page, whatever the page still says", () => {
  const app = bridgeOnly()
  app.state({ switchedOn: false, pendingLoad: true })

  assert.equal(app.pool.navigate(CALENDAR), false)
  assert.equal(app.pool.back(), false)
  assert.equal(app.pool.cancelLoad(), false)
  assert.deepEqual(app.afterStart(), [])
})

test("back from the page on screen goes to the app", () => {
  const app = bridgeOnly()
  app.state({})

  assert.equal(app.pool.back(), true)
  assert.deepEqual(app.sent("back"), [{ action: "back" }])
})

test("a load can be cancelled only while one is under way", () => {
  const app = bridgeOnly()
  app.state({})
  assert.equal(app.pool.cancelLoad(), false)

  app.state({ pendingLoad: true })

  assert.equal(app.pool.cancelLoad(), true)
  assert.deepEqual(app.sent("cancelLoad"), [{ action: "cancelLoad" }])
})

test("moving on within the page abandons a load under way, and only then", () => {
  const app = bridgeOnly()
  app.state({})
  app.pool.abandonLoad()
  app.state({ current: false, pendingLoad: true })
  app.pool.abandonLoad()

  app.state({ pendingLoad: true, switchedOn: false })
  app.pool.abandonLoad()

  app.state({ pendingLoad: true })
  app.pool.abandonLoad()

  assert.deepEqual(app.sent("abandonLoad"), [{ action: "abandonLoad" }])
})

// ------------------------------------------------------------ what the page tells the app

test("what the page says about itself reaches the app as messages", () => {
  const app = bridgeOnly()
  app.state()

  app.pool.pageLoaded("owner-a", false, true)
  app.pool.typing(true)
  app.pool.refreshingInPlace()
  app.pool.refreshEnded()
  app.pool.dataChanged()
  app.pool.reloadPage()
  app.pool.visitFailed(`${INBOX}/missing`)

  assert.deepEqual(app.afterStart(), [
    { action: "pageLoaded", owner: "owner-a", keep: false, enabled: true },
    { action: "typing", typing: true },
    { action: "refreshingInPlace" },
    { action: "refreshEnded" },
    { action: "dataChanged" },
    { action: "reloadPage" },
    { action: "failed", url: `${INBOX}/missing` },
  ])
})

test("a reload is asked for only by the page on screen with nothing loading behind it, which is told whether the app will make it", () => {
  const app = bridgeOnly()
  assert.equal(app.pool.reloadPage(), false, "before the app has said anything")

  app.state({ pendingLoad: true })
  assert.equal(app.pool.reloadPage(), false)
  app.state({ current: false })
  assert.equal(app.pool.reloadPage(), false)
  app.state()
  assert.equal(app.pool.reloadPage(), true)
  app.state({ switchedOn: false })
  assert.equal(app.pool.reloadPage(), true, "with the pool off too, as the site may have rested its live updates")

  assert.deepEqual(app.sent("reloadPage"), [{ action: "reloadPage" }, { action: "reloadPage" }])
})

test("each load tells the app where the page landed before what the page says about itself", () => {
  const app = page()
  app.posted.length = 0

  app.fire("turbo:load", {})

  assert.deepEqual(app.actions(), ["loaded", "pageLoaded", "preload"])
  assert.deepEqual(app.sent("loaded"), [{ action: "loaded", url: INBOX }])
})

test("an app page without the session markers tells the app the pool is off once Turbo has loaded it", () => {
  const app = page({ metas: {} })
  app.state({ current: false, switchedOn: false })
  assert.deepEqual(app.sent("pageLoaded"), [], "nothing as the page starts, before its head is read")

  app.fire("turbo:load", {})

  assert.deepEqual(app.sent("pageLoaded"), [{ action: "pageLoaded", owner: "", keep: true, enabled: false }])
})

test("a page without the session markers outside the app's scope tells the app nothing", () => {
  const app = page({ metas: {} })
  app.state({ scope: "/portal/" })

  app.fire("turbo:load", {})

  assert.deepEqual(app.sent("pageLoaded"), [])
})

test("a page without the session markers tells the app nothing before the app has said its scope", () => {
  const app = page({ metas: {} })

  app.fire("turbo:load", {})

  assert.deepEqual(app.sent("pageLoaded"), [])
})

test("a stand-in page marked page-pool-quiet tells the app nothing", () => {
  const app = page({ metas: { "page-pool-quiet": "" } })

  app.fire("turbo:load", {})

  assert.deepEqual(app.sent("pageLoaded"), [])
})

test("the bridge added again to the same page does nothing more", () => {
  const app = bridgeOnly()
  const bridge = app.pool

  vm.runInContext(BRIDGE, app.window)
  app.fire("turbo:load", {})

  assert.equal(app.window.PagePool, bridge)
  assert.equal(app.sent("loaded").length, 1)
})

// ------------------------------------------------------------ back, with every script on the page

test("back with nothing behind in the pool stays put rather than step into this web view's history from before the pool reused it", () => {
  const app = page()
  app.state({})

  app.back()

  assert.equal(app.browserBack.length, 0)
  assert.equal(app.sent("back").length, 1)
})

test("with the pool switched off, back goes back in the page's own history", () => {
  const app = page()
  app.state({ switchedOn: false })

  app.back()

  assert.equal(app.browserBack.length, 1)
  assert.equal(app.sent("back").length, 0)
})

test("a page out of sight goes back in its own history", () => {
  const app = page()
  app.state({ current: false })

  app.back()

  assert.equal(app.browserBack.length, 1)
})

// ------------------------------------------------------------ the site's back arrow

test("the site's back arrow is told whether back has a page to go to", () => {
  const app = page()

  app.state({ canGoBack: true })
  assert.equal(app.window.__pagePoolCanGoBack(), true)

  app.state({ canGoBack: false })
  assert.equal(app.window.__pagePoolCanGoBack(), false)
})

test("a step taken within the page counts as somewhere for the back arrow to go", () => {
  const app = page({ metas: { "session-owner": "owner-a", "page-pool-enabled": "true", "page-pool-scope": "/app/inbox" } })
  app.state({ canGoBack: false })

  app.fire("turbo:visit", { url: `${INBOX}/2026-12-08`, action: "advance" })

  assert.equal(app.window.__pagePoolCanGoBack(), true)
})

test("a page that just left the screen for a page loading behind still answers the back arrow, for a moment", () => {
  const app = page()
  app.state({ current: false, justLeftFor: 1000, canGoBack: true })

  assert.equal(app.window.__pagePoolCanGoBack(), true)
})

test("a page loading behind counts as somewhere for the back arrow to go, as back cancels it", () => {
  const app = page()
  app.state({ pendingLoad: true, canGoBack: true })

  assert.equal(app.window.__pagePoolCanGoBack(), true)
  app.back()
  assert.deepEqual(app.sent("cancelLoad"), [{ action: "cancelLoad" }])
})

test("a page out of sight leaves the back arrow to its own history, as it does back", () => {
  const app = page()
  app.state({ current: false, canGoBack: true })

  assert.equal(app.window.__pagePoolCanGoBack(), null)
})

test("with the pool switched off, the back arrow is left to the page's own history", () => {
  const app = page()
  app.state({ switchedOn: false, canGoBack: true })

  assert.equal(app.window.__pagePoolCanGoBack(), null)
})

test("with the site's pool marker off, the back arrow is left to the page's own history", () => {
  const app = page({ metas: { "session-owner": "owner-a", "page-pool-enabled": "false" } })
  app.state({ canGoBack: true })

  assert.equal(app.window.__pagePoolCanGoBack(), null)
})

// ------------------------------------------------------------ pages to load while quiet

test("the page's list of pages to load while the app is quiet is passed on, for the app to check", () => {
  const app = page({ metas: { "session-owner": "owner-a", "page-pool-enabled": "true", "page-pool-preload": "/app/overview /app/inbox" } })

  assert.deepEqual(app.sent("preload"), [{ action: "preload", paths: "/app/overview /app/inbox" }])
})


test("the app takes Turbo's full reload from any of the app's pages while the pool is on", () => {
  const app = page()
  app.state({ current: false, switchedOn: false })
  assert.equal(app.pool.pageInvalidated(CALENDAR), false, "with the pool off, Hotwire reloads it")

  app.state({ current: false })
  assert.equal(app.pool.pageInvalidated("https://evil.example.com/app/inbox"), false, "nor for another site's page")
  assert.equal(app.pool.pageInvalidated(CALENDAR), true)

  assert.deepEqual(app.sent("pageInvalidated"), [{ action: "pageInvalidated", url: CALENDAR }])
})

test("a page the app took Turbo's reload from doesn't report the old page landing", () => {
  const app = page()
  app.window.__pagePoolInvalidated = true

  app.fire("turbo:load")

  assert.deepEqual(app.sent("loaded"), [])
})

// ------------------------------------------------------------ the site's settings

test("the page reads the app's scope from the answers the app pushed", () => {
  const app = bridgeOnly()
  assert.equal(app.pool.scope, "", "before the app has said anything")

  app.state({})
  assert.equal(app.pool.scope, "/app/")

  app.state({ scope: undefined })
  assert.equal(app.pool.scope, "")
})

test("the site's settings reach the app as they were written", () => {
  const app = bridgeOnly()

  app.pool.configure('{"scope":"/app/"}')

  assert.deepEqual(app.sent("configure"), [{ action: "configure", json: '{"scope":"/app/"}' }])
})

test("each load hands the app the site's settings before what the page says about itself", () => {
  const config = '{"scope":"/app/","sparePath":"/app/page_pool/spare"}'
  const app = page({ metas: { "session-owner": "owner-a", "page-pool-enabled": "true", "page-pool-config": config } })
  app.posted.length = 0

  app.fire("turbo:load", {})

  assert.deepEqual(app.actions(), ["loaded", "configure", "pageLoaded", "preload"])
  assert.deepEqual(app.sent("configure"), [{ action: "configure", json: config }])
})

test("a page without the session markers hands the app no settings", () => {
  const app = page({ metas: { "page-pool-config": '{"scope":"/elsewhere/"}' } })
  app.state({})

  app.fire("turbo:load", {})

  assert.deepEqual(app.sent("configure"), [])
})
