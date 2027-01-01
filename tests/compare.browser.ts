// Opens the before and after page of a real preview in Chrome. tests/dokku.test.sh runs it.
import assert from 'node:assert/strict'
import { chromium, type Frame, type Page } from 'playwright-core'

const { COMPARE_HOST, COMPARE_PORT, CHROME_PATH } = process.env
const site = `http://${COMPARE_HOST}`

const openFrame = async (page: Page, name: string): Promise<Frame> => {
  const frame = await (await page.waitForSelector(`#${name}`)).contentFrame()
  assert.ok(frame)
  return frame
}

const waitFor = async (expected: unknown, read: () => Promise<unknown>, message: string): Promise<void> => {
  const deadline = Date.now() + 10_000
  const check = async (): Promise<void> => {
    const value = await read().catch((error: Error) => error.message)
    if (JSON.stringify(value) === JSON.stringify(expected)) {
      process.stdout.write(`ok: ${message}\n`)
      return
    }
    if (Date.now() > deadline) assert.deepEqual(value, expected, message)
    await new Promise((resolve) => setTimeout(resolve, 100))
    return check()
  }
  await check()
}

const browser = await chromium.launch({
  ...(CHROME_PATH ? { executablePath: CHROME_PATH } : { channel: 'chrome' }),
  args: [
    `--host-resolver-rules=MAP ${COMPARE_HOST}:80 127.0.0.1:${COMPARE_PORT}`,
    // Service workers need HTTPS, which ends at the reverse proxy in front of the real server.
    `--unsafely-treat-insecure-origin-as-secure=${site}`,
    '--no-proxy-server'
  ]
})

try {
  const page = await browser.newPage({ viewport: { width: 1000, height: 600 } })
  await page.goto(`${site}/__compare/?path=/scroll.html`)
  const before = await openFrame(page, 'before')
  const after = await openFrame(page, 'after')
  const readBoth = (expression: string) => async (): Promise<unknown[]> =>
    [await before.evaluate(expression), await after.evaluate(expression)]
  const scrollTo = (frame: Frame, element: string, top: number) =>
    frame.evaluate(`document.querySelector('${element}').scrollTo(0, ${top})`)

  await waitFor(['live', '2'], readBoth('document.title'), 'the live site is before, the preview after')
  await waitFor(['/scroll.html', '/scroll.html'], readBoth('location.pathname'), 'both know their real address')

  const readLine = () => page.evaluate("getComputedStyle(document.querySelector('#stage')).getPropertyValue('--split')")
  await waitFor(true, async () => Number.parseFloat(String(await readLine())) > 70, 'the line moves by itself at first')
  await waitFor('50%', readLine, 'and comes back to the middle')

  const pageTop = readBoth('scrollY')
  await scrollTo(after, 'html', 300)
  await waitFor([300, 300], pageTop, 'scrolling the preview scrolls the live site')
  await scrollTo(before, 'html', 120)
  await waitFor([120, 120], pageTop, 'and the other way round')
  await scrollTo(before, 'html', 2300)
  const end = await after.evaluate('document.documentElement.scrollHeight - innerHeight')
  await waitFor([2300, end], pageTop, 'the shorter page does not pull the longer one back')
  await scrollTo(after, '.list', 250)
  await waitFor([250, 250], readBoth("document.querySelector('.list').scrollTop"), 'a list inside the page follows too')

  await scrollTo(before, 'html', 0)
  await before.click('a')
  await waitFor(['?second', '?second'], readBoth('location.search'), 'opening a page opens it in both')
  await waitFor(['live', '2'], readBoth('document.title'), 'each still in its own version')

  await before.evaluate('location.reload()').catch(() => {})
  await waitFor(['live', '2'], readBoth('document.title'), 'a reload stays on the live site')

  await page.reload()
  await waitFor('Before and after', () => page.title(), "the app's own service worker leaves the page alone")
} finally {
  await browser.close()
}
