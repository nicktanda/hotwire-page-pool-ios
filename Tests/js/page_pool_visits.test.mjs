// Runs page-pool.js, page-pool-navigation.js and page-pool-visits.js in a
// stubbed JS context, with the bridge as recorders (it has its own tests).
// Run with: node --test Tests/js/

import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const RESOURCES = "../../Sources/HotwirePagePool/Resources/"
const read = (name) => readFileSync(new URL(`${RESOURCES}${name}`, import.meta.url), "utf8")
const SCRIPT = read("page-pool-visits.js")
const POOL_SCRIPT = read("page-pool.js")
const POOL_NAVIGATION_SCRIPT = read("page-pool-navigation.js")
const ORIGIN = "https://app.example.com"
const INBOX = `${ORIGIN}/app/inbox`
const CALENDAR = `${ORIGIN}/app/schedules/me`

const recorder = () => {
  const calls = []
  const fn = (...args) => {
    calls.push(args)
    return fn.returns
  }
  fn.calls = calls
  fn.returns = undefined
  return fn
}

function page({ at = INBOX, pool = true, webSupportsPool = true, scope = null, appScope = "/app/", turbo = true } = {}) {
  const window = new EventTarget()
  const document = new EventTarget()
  const browserBack = recorder()
  const hotwireHeardOfFailure = recorder()
  const proposedToHotwire = recorder()

  Object.assign(window, {
    window,
    document,
    URL,
    location: new URL(at),
    history: { back: browserBack },
    turboNative: {
      visitProposedToLocation: proposedToHotwire,
      visitRequestFailedWithStatusCode: hotwireHeardOfFailure,
      visitLocationWithOptionsAndRestorationIdentifier: recorder(),
    },
    Turbo: {
      navigator: {
        locationWithActionIsSamePage: () => false,
        location: new URL(at),
        restorationIdentifier: "restoration",
      },
    },
  })
  if (pool) {
    window.PagePool = { navigate: recorder(), back: recorder(), cancelLoad: recorder(), abandonLoad: recorder(), typing: recorder(), refreshEnded: recorder(), scope: appScope }
    window.PagePool.navigate.returns = true
    window.PagePool.back.returns = true
    window.PagePool.cancelLoad.returns = false
  }
  document.querySelector = (selector) => {
    if (webSupportsPool && selector === 'meta[name="page-pool-enabled"]') return { content: "true" }
    if (scope && selector === 'meta[name="page-pool-scope"]') return { content: scope }
    return null
  }

  if (!turbo) delete window.Turbo

  // In the order iOS adds them: the pool's at the document's start, page-pool-visits.js at its end.
  vm.createContext(window)
  vm.runInContext(POOL_SCRIPT, window)
  vm.runInContext(POOL_NAVIGATION_SCRIPT, window)
  vm.runInContext(SCRIPT, window)

  return {
    window,
    browserBack,
    hotwireHeardOfFailure,
    failVisit: (url, status) => window.turboNative.visitRequestFailedWithStatusCode({ location: new URL(url) }, status),
    visit: (url, options = {}) => window.turboNative.visitProposedToLocation(new URL(url), options),
    turboVisit: (url, action) => document.dispatchEvent(new CustomEvent("turbo:visit", { detail: { url, action } })),
    popstate: () => window.dispatchEvent(new Event("popstate")),
    submitStart: () => document.dispatchEvent(new Event("turbo:submit-start")),
    back: () => window.history.back(),
    visitedNatively: () => window.turboNative.visitLocationWithOptionsAndRestorationIdentifier.calls.map(([location]) => location.toString()),
    proposedToHotwire: () => proposedToHotwire.calls.map(([location]) => location.toString()),
  }
}

// ------------------------------------------------------------ handing visits to the pool

test("a forward visit to another page goes to the app's page pool", () => {
  const app = page()

  app.visit(CALENDAR)

  assert.deepEqual(app.window.PagePool.navigate.calls, [[CALENDAR]])
  assert.deepEqual(app.visitedNatively(), [])
})

test("a visit is left to Hotwire until the site switches the pool on", () => {
  const app = page({ webSupportsPool: false })

  app.visit(CALENDAR)

  assert.deepEqual(app.window.PagePool.navigate.calls, [])
  assert.deepEqual(app.visitedNatively(), [])
  assert.deepEqual(app.proposedToHotwire(), [CALENDAR])
})

test("a visit is left to Hotwire in an app without the pool", () => {
  const app = page({ pool: false })

  app.visit(CALENDAR)

  assert.deepEqual(app.visitedNatively(), [])
  assert.deepEqual(app.proposedToHotwire(), [CALENDAR])
})

test("a visit is left to Hotwire on a page without Turbo", () => {
  const app = page({ turbo: false })

  app.visit(CALENDAR)

  assert.deepEqual(app.window.PagePool.navigate.calls, [])
  assert.deepEqual(app.proposedToHotwire(), [CALENDAR])
})

test("a replace visit stays in this page", () => {
  const app = page()

  app.visit(CALENDAR, { action: "replace" })

  assert.deepEqual(app.window.PagePool.navigate.calls, [])
  assert.deepEqual(app.visitedNatively(), [CALENDAR])
})

test("a form's result stays in the page that sent it", () => {
  const app = page()

  app.visit(CALENDAR, { action: "advance", response: { statusCode: 200 } })

  assert.deepEqual(app.window.PagePool.navigate.calls, [])
})

test("a link that only changes this page's query stays in this page", () => {
  const app = page()

  app.visit(`${INBOX}?page=2`)

  assert.deepEqual(app.window.PagePool.navigate.calls, [])
  assert.deepEqual(app.visitedNatively(), [`${INBOX}?page=2`])
})

test("a visit the pool turns down is made in this page instead", () => {
  const app = page()
  app.window.PagePool.navigate.returns = false

  app.visit(CALENDAR)

  assert.deepEqual(app.visitedNatively(), [CALENDAR])
})

test("a page outside the app's scope is left to the native side", () => {
  const app = page()

  app.visit(`${ORIGIN}/users/sign_in`)

  assert.deepEqual(app.window.PagePool.navigate.calls, [])
  assert.deepEqual(app.visitedNatively(), [])
  assert.deepEqual(app.proposedToHotwire(), [`${ORIGIN}/users/sign_in`])
})

test("a page on another origin is left to the native side, even within the app's scope", () => {
  const app = page()

  app.visit("https://other.example.com/app/schedules/me")
  app.visit("http://app.example.com/app/schedules/me")

  assert.deepEqual(app.window.PagePool.navigate.calls, [])
  assert.deepEqual(app.visitedNatively(), [])
  assert.deepEqual(app.proposedToHotwire(), ["https://other.example.com/app/schedules/me", "http://app.example.com/app/schedules/me"])
})

test("every page is left to the native side until the app has said its scope", () => {
  const app = page({ appScope: "" })

  app.visit(CALENDAR)

  assert.deepEqual(app.window.PagePool.navigate.calls, [])
  assert.deepEqual(app.proposedToHotwire(), [CALENDAR])
})

test("the app's scope is the site's, whatever it is called", () => {
  const app = page({ at: `${ORIGIN}/portal/inbox`, appScope: "/portal/" })

  app.visit(`${ORIGIN}/portal/schedules/me`)
  app.visit(CALENDAR)

  assert.deepEqual(app.window.PagePool.navigate.calls, [[`${ORIGIN}/portal/schedules/me`]])
  assert.deepEqual(app.proposedToHotwire(), [CALENDAR])
})

test("the script added again to the same page does nothing more", () => {
  const app = page()

  vm.runInContext(SCRIPT, app.window)
  app.failVisit(`${INBOX}/missing`, 404)

  assert.equal(app.hotwireHeardOfFailure.calls.length, 1)
})

// ----------------------------------------------------------------------------- back

test("back abandons a page loading behind before anything else", () => {
  const app = page()
  app.window.PagePool.cancelLoad.returns = true

  app.back()

  assert.equal(app.window.PagePool.back.calls.length, 0)
  assert.equal(app.browserBack.calls.length, 0)
})

test("back with nothing on this page's own history goes to the page behind in the pool", () => {
  const app = page()

  app.back()

  assert.equal(app.window.PagePool.back.calls.length, 1)
  assert.equal(app.browserBack.calls.length, 0)
})

test("back steps through visits that stayed on this page, such as another week, first", () => {
  const app = page({ at: CALENDAR })
  app.turboVisit(`${CALENDAR}?date=2026-10-21`, "advance")

  app.back()

  assert.equal(app.browserBack.calls.length, 1)
  assert.equal(app.window.PagePool.back.calls.length, 0)
})

test("a visit to another page starts the steps on this page again", () => {
  const app = page({ at: CALENDAR })
  app.turboVisit(`${CALENDAR}?date=2026-10-21`, "advance")
  app.turboVisit(INBOX, "advance")

  app.back()

  assert.equal(app.window.PagePool.back.calls.length, 1)
})

test("a visit back through history leaves the steps on this page as they were", () => {
  const app = page({ at: CALENDAR })
  app.turboVisit(`${CALENDAR}?date=2026-10-21`, "advance")
  app.turboVisit(INBOX, "restore")

  app.back()

  assert.equal(app.browserBack.calls.length, 1)
  assert.equal(app.window.PagePool.back.calls.length, 0)
})

test("each step back on this page takes one off", () => {
  const app = page({ at: CALENDAR })
  app.turboVisit(`${CALENDAR}?date=2026-10-21`, "advance")
  app.popstate()

  app.back()

  assert.equal(app.window.PagePool.back.calls.length, 1)
})

test("steps back past the start of this page do not swallow the next visit on it", () => {
  const app = page({ at: CALENDAR })
  app.popstate()
  app.popstate()
  app.turboVisit(`${CALENDAR}?date=2026-10-21`, "advance")

  app.back()

  assert.equal(app.browserBack.calls.length, 1)
  assert.equal(app.window.PagePool.back.calls.length, 0)
})

test("the pool reusing this page clears its steps", () => {
  const app = page({ at: CALENDAR })
  app.turboVisit(`${CALENDAR}?date=2026-10-21`, "advance")

  app.window.__resetInPageSteps()
  app.back()

  assert.equal(app.window.PagePool.back.calls.length, 1)
})

test("back with nothing behind in the pool goes back in the browser's own history", () => {
  const app = page()
  app.window.PagePool.back.returns = false

  app.back()

  assert.equal(app.browserBack.calls.length, 1)
})

// ---------------------------------------------------- a page still loading behind

test("moving on within this page cancels a page still loading behind it", () => {
  const app = page()

  app.visit(`${INBOX}?page=2`, { action: "replace" })

  assert.equal(app.window.PagePool.abandonLoad.calls.length, 1)
})

test("a refresh of this page, such as one the server broadcasts, leaves a page loading behind alone", () => {
  const app = page()

  app.visit(INBOX, { action: "replace" })

  assert.equal(app.window.PagePool.abandonLoad.calls.length, 0)
})

test("a visit made in the page that the server answers with an error is reported to the app first, with the address that failed", () => {
  const app = page()
  const order = []
  app.window.PagePool.visitFailed = (url) => order.push(["app", url])
  const hotwire = app.window.turboNative.visitRequestFailedWithStatusCode
  app.window.turboNative.visitRequestFailedWithStatusCode = hotwire

  app.failVisit(`${INBOX}/missing`, 404)

  assert.deepEqual(order, [["app", `${INBOX}/missing`]])
  assert.equal(app.hotwireHeardOfFailure.calls.length, 1, "Hotwire still hears of it")
})

test("sending a form from this page cancels a page still loading behind it", () => {
  const app = page()

  app.submitStart()

  assert.equal(app.window.PagePool.abandonLoad.calls.length, 1)
})

test("a visit handed to the pool leaves the pool to decide about the page loading behind", () => {
  const app = page()

  app.visit(CALENDAR)

  assert.equal(app.window.PagePool.abandonLoad.calls.length, 0)
})

test("with the pool switched off, back goes back in the page's own history", () => {
  const app = page({ webSupportsPool: false })

  app.back()

  assert.equal(app.window.PagePool.back.calls.length, 0)
  assert.equal(app.browserBack.calls.length, 1)
})

test("the page's own back is left for the app to fall back on", () => {
  const app = page()

  app.window.__pagePoolHistoryBack()

  assert.equal(app.browserBack.calls.length, 1)
})

// ------------------------------------------------------------ a page that declares its scope

const CALENDAR_SCOPE = "/app/schedules/me"
const WEEK = (date) => `${ORIGIN}/app/schedules/me/${date}`

test("a visit to another week of a page that declares its scope stays in the page", () => {
  const app = page({ at: WEEK("2026-10-19"), scope: CALENDAR_SCOPE })

  app.visit(WEEK("2026-10-26"))

  assert.deepEqual(app.window.PagePool.navigate.calls, [])
  assert.deepEqual(app.visitedNatively(), [WEEK("2026-10-26")])
})

test("the page's own address without a week is within its scope too, as the calendar tab is", () => {
  const app = page({ at: WEEK("2026-11-02"), scope: CALENDAR_SCOPE })

  app.visit(`${ORIGIN}/app/schedules/me`)

  assert.deepEqual(app.window.PagePool.navigate.calls, [])
})

test("a visit outside the declared scope still goes to the pool", () => {
  const app = page({ at: WEEK("2026-10-19"), scope: CALENDAR_SCOPE })

  app.visit(INBOX)

  assert.deepEqual(app.window.PagePool.navigate.calls, [[INBOX]])
})

test("a path that only starts the same, such as a sibling page, is outside the scope", () => {
  const app = page({ at: WEEK("2026-10-19"), scope: CALENDAR_SCOPE })

  app.visit(`${ORIGIN}/app/schedules/meetings`)

  assert.equal(app.window.PagePool.navigate.calls.length, 1)
})

test("back steps through the weeks visited within the scope before leaving the page", () => {
  const app = page({ at: WEEK("2026-10-19"), scope: CALENDAR_SCOPE })
  app.turboVisit(WEEK("2026-10-26"), "advance")
  app.turboVisit(WEEK("2026-11-02"), "advance")

  app.back()

  assert.equal(app.browserBack.calls.length, 1)
  assert.equal(app.window.PagePool.back.calls.length, 0)
})

