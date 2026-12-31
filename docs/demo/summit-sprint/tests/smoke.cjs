'use strict'
// Run with node tests/smoke.cjs (Node 20+, no installation).
// Only run trusted local game code. A vm context is not a security sandbox.
// These tests exercise the shipped script, not a separate implementation.
// Browser layout, pixel rendering, touch delivery and OS permissions require manual QA.
const test = require('node:test')
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { join } = require('node:path')
const vm = require('node:vm')

const html = readFileSync(join(__dirname, '..', 'index.html'), 'utf8')
const scripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)]
assert.equal(scripts.length, 1, 'Expected a single inline game script in index.html')
const game = new vm.Script(scripts[0][1], { filename: 'index.html:game' })
const fixture = 'https://sheng-wei-tsai.github.io/neoquest.nvim/demo/summit-sprint/?route=2026-12-31'

function launch({ href = fixture, language = 'en-AU', storage = new Map(), denyCopy = false,
  share, files = true, phone = true, device = {}, today } = {}) {
  const el = {}, labels = [], effects = {}, timers = new Map()
  let clock = 0, timerId = 0, keydown
  const drawing = {
    fillRect() {}, drawImage() {}, fillText() {},
    createLinearGradient() { return { addColorStop() {} } }
  }
  function element(tag) {
    const node = {
      style: {}, dataset: {}, children: [], disabled: false,
      setAttribute(name, value) { this[name] = value },
      append(child) { this.children.push(child) },
      focus() { effects.focus = this },
      select() { effects.selected = this },
      click() {
        if (tag === 'a') effects.download = this.download
        else if (!this.disabled) return this.onclick()
      }
    }
    if (tag === 'canvas') {
      node.getContext = () => drawing
      node.toDataURL = type => {
        effects.image = [type, node.width, node.height]
        return 'data:' + type + ';base64,' + btoa('mock')
      }
    }
    return node
  }
  for (const [, tag, attrs] of html.split('<script>')[0].matchAll(/<(\w+)\b([^>]*)>/g)) {
    const id = attrs.match(/\bid="([^"]+)"/)?.[1]
    const label = attrs.match(/\bdata-t="([^"]+)"/)?.[1]
    if (!id && !label) continue
    const node = element(tag)
    if (id) el[id] = node
    if (label) {
      node.dataset.t = label
      labels.push(node)
    }
  }
  const document = {
    documentElement: {}, createElement: element,
    getElementById: id => el[id],
    querySelectorAll: selector => selector === '[data-t]' ? labels : [],
    addEventListener(name, callback) { if (name === 'keydown') keydown = callback }
  }
  const context = vm.createContext({
    document, location: new URL(href), URL,
    File, atob, Uint8Array,
    ...(today && { Date: class extends Date { constructor(...args) { super(...(args.length ? args : [today])) } } }),
    navigator: { language, ...device, ...(share && { share, canShare: data => files && !!data.files }), clipboard: { async writeText(text) {
      if (denyCopy) throw new Error('Clipboard disabled')
      effects.clipboard = text
    } } },
    localStorage: {
      getItem: key => storage.get(key) ?? null,
      setItem: (key, value) => storage.set(key, String(value))
    },
    performance: { now: () => clock },
    setInterval(fn) { timers.set(++timerId, fn); return timerId },
    clearInterval(id) { timers.delete(id) },
    matchMedia: query => ({ matches: query.includes('coarse') ? phone : true })
  })
  game.runInContext(context, { timeout: 2000 })
  return {
    el, effects, timers, document,
    state: expr => vm.runInContext(expr, context),
    press: (key, options) => keydown({ key, ...options }),
    // A delayed timer frame should use elapsed time, independent of tick frequency.
    advance(ms, deliver = true) {
      clock += ms
      if (deliver) for (const callback of timers.values()) callback()
    }
  }
}

test('Starts on line 4. Counts, ignored keys and Escape do not start the clock.', () => {
  const { el, timers, press } = launch()
  assert.equal(el.game['aria-label'], 'Line 4 → 6')
  assert.equal(el.numbers.children.length, 6)
  for (const flag of ['ctrlKey', 'metaKey', 'shiftKey', 'altKey', 'isComposing', 'repeat']) {
    press('j', { [flag]: true })
  }
  press('3')
  assert.equal(el.count.textContent, '3 ×')
  press('Escape')
  assert.equal(el.count.textContent, '')
  assert.equal(timers.size, 0)
  press('j')
  assert.equal(timers.size, 1)
  assert.equal(el.score.textContent, '00')
  press('j')
  assert.equal(el.score.textContent, '01')
  press('6'); press('k')
  assert.match(el.game['aria-label'], /^Line 1 /)
  press('6'); press('j')
  assert.match(el.game['aria-label'], /^Line 7 /)
})

test('Keyboard, button clicks and replay all generate the same 25-gem daily route.', () => {
  const g = launch()
  function play(click) {
    const route = []
    for (let n = 1; n <= 25; n++) {
      const delta = g.state('target - pos')
      assert.ok(Math.abs(delta) >= 1 && Math.abs(delta) <= 6)
      route.push(delta)
      if (click) {
        g.el.numbers.children[Math.abs(delta) - 1].click()
        g.el[delta > 0 ? 'down' : 'up'].click()
      } else {
        g.press(String(Math.abs(delta)))
        g.press(delta > 0 ? 'j' : 'k')
      }
      assert.equal(Number(g.el.score.textContent), n)
      assert.equal(g.el.count.textContent, '')
    }
    return route
  }
  const first = play(false)
  g.advance(20000)
  g.el.again.click()
  assert.equal(g.el.score.textContent, '00')
  assert.equal(g.el.result.hidden, true)
  assert.deepEqual(play(true), first)
})

test('A late key at the deadline cannot score, even if the timer callback is delayed.', () => {
  const g = launch()
  g.press('j')
  g.advance(10000)
  assert.equal(g.el.meter.style.width, '50%')
  g.advance(9999)
  assert.equal(g.el.result.hidden, true)
  g.advance(1, false)
  g.press('j')
  assert.equal(g.el.time.textContent, '0.0s')
  assert.equal(g.el.result.hidden, false)
  assert.equal(g.el.score.textContent, '00')
  assert.equal(g.el.down.disabled, true)
  assert.equal(g.effects.focus, g.el.again)
  assert.equal(g.timers.size, 0)
})

test('Switching languages preserves points. Records persist only for the same route.', () => {
  const storage = new Map()
  const g = launch({ language: 'zh-TW', storage })
  assert.equal(g.document.documentElement.lang, 'zh-Hant')
  assert.equal(g.el.again.textContent, '再玩一次')
  g.el.down.click(); g.el.down.click()
  g.el.lang.click()
  assert.equal(g.document.documentElement.lang, 'en')
  assert.equal(g.el.again.textContent, 'Play again')
  assert.equal(g.el.score.textContent, '01')
  g.advance(20000)
  assert.equal(launch({ storage }).state('record'), 1)
  assert.equal(launch({ storage, href: fixture.replace('12-31', '12-30') }).state('record'), 0)
})

test('Shared links use the route only. Card requests PNG at 1200 × 630.', async () => {
  const g = launch({ href: fixture + '&private=discard#local' })
  g.press('j'); g.press('j')
  g.advance(20000)
  await g.el.share.click()
  assert.ok(g.effects.clipboard.endsWith(fixture))
  assert.doesNotMatch(g.effects.clipboard, /discard|#local/)
  g.el.save.click()
  assert.equal(g.effects.download, 'NeoQuest-2026-12-31-1.png')
  assert.deepEqual(g.effects.image, ['image/png', 1200, 630])
})

test('Offline fallback selects the score without exposing a local path.', async () => {
  const g = launch({ href: 'file:///private/folder/game.html', denyCopy: true })
  g.press('j')
  g.advance(20000)
  await g.el.share.click()
  assert.equal(g.el.manual.hidden, false)
  assert.equal(g.effects.selected, g.el.manual)
  assert.ok(g.el.manual.value.endsWith('https://github.com/Sheng-wei-Tsai/neoquest.nvim'))
  assert.doesNotMatch(g.el.manual.value, /private|file:/)
})

test('Private preview origins never escape in score text or manual fallback.', async () => {
  for (const origin of ['http://localhost:8765','http://127.0.0.1:8080',
    'http://[::1]:3000','http://192.168.1.2','https://lab.local','https://dev.intranet']) {
    for (const denyCopy of [false,true]) {
      const g = launch({href: origin + '/private/path/?route=2026-12-31&key=hidden',denyCopy})
      g.press('2'); g.press('j'); g.advance(20000)
      await g.el.share.click()
      const text = denyCopy ? g.el.manual.value : g.effects.clipboard
      assert.ok(text.endsWith('https://github.com/Sheng-wei-Tsai/neoquest.nvim'), text)
      assert.doesNotMatch(text, /hidden|private|localhost/)
      assert.match(text, /1 gem in 20s/)
    }
  }
})

test('A slower stale tab cannot overwrite a higher score on the same route.', () => {
  const storage = new Map()
  const a = launch({ storage })
  const b = launch({ storage })
  for (let i=0;i<2;i++) {
    const d = a.state('target-pos')
    a.press(String(Math.abs(d)))
    a.press(d>0?'j':'k')
  }
  a.advance(20000)
  b.press('2'); b.press('j'); b.advance(20000)
  assert.equal(b.state('record'),2)
  assert.equal(launch({ storage }).state('record'),2)
})

test('Keyboard accumulates Vim counts, bounds to the buffer, and Escape cancels.', () => {
  for(const keys of ['22j','12j','7j','10j','1234567890j']) {
    const g=launch()
    for(const key of keys)g.press(key)
    assert.equal(g.state('pos'),6,keys)
    g.press('7');g.press('k')
    assert.equal(g.state('pos'),0)
  }
  const g=launch()
  g.press('2');g.press('2');g.press('Escape');g.press('j')
  assert.equal(g.state('pos'),4)
  g.el.numbers.children[1].click();g.el.numbers.children[1].click()
  assert.equal(g.state('prefix'),0)
})

test('An old clipboard promise cannot write a message over a new round.', async () => {
  const g=launch({denyCopy:true})
  g.press('j');g.advance(20000)
  const writing=g.el.share.click()
  g.el.again.click()
  await writing
  assert.equal(g.el.manual.hidden,true)
  assert.equal(g.el.msg.textContent,'')
})

test('Disabled storage still permits play, local best, replay and sharing.', async () => {
  const blocked = () => { throw new Error('No access') }
  const g = launch({ storage: { get: blocked, set: blocked } })
  g.press('2'); g.press('j'); g.advance(20000)
  assert.equal(g.el.best.textContent, '1')
  assert.equal(g.el.stats.textContent, '1 move · best 1')
  await g.el.share.click()
  assert.ok(g.effects.clipboard.endsWith(fixture))
  g.el.again.click()
  assert.equal(g.el.best.textContent, '1')
  assert.equal(g.el.score.textContent, '00')
})

test('Reloading a shared route yields the same targets in either language.', () => {
  function path(language, href) {
    const g = launch({ language, href })
    const targets = []
    for (let i = 0; i < 12; i++) {
      targets.push(g.state('target'))
      const delta = g.state('target - pos')
      g.press(String(Math.abs(delta)))
      g.press(delta > 0 ? 'j' : 'k')
    }
    return targets
  }
  const a = path('zh-TW', fixture)
  assert.deepEqual(path('en-AU', fixture + '#ignored'), a)
  assert.notDeepEqual(path('zh-TW', fixture.replace('12-31','12-30')), a)
})

test('Until the first gem, the hint says in words which key to press and how often.', () => {
  const en = launch()
  en.press('j')
  assert.equal(en.el.hint.textContent, 'Press j once more for your first gem.')
  const lost = launch()
  lost.press('k')
  assert.equal(lost.el.hint.textContent, 'Press j 3 more times for your first gem.')
  const zh = launch({ language: 'zh-TW' })
  zh.press('6'); zh.press('j')
  assert.equal(zh.el.hint.textContent, '再按 1 次 k，拿到第一顆寶石。')
  zh.press('k')
  assert.match(zh.el.hint.textContent, /^第 6 行 → /)
})

test('Caps Lock and non-Latin input modes still play. Latin layouts keep their own letters.', () => {
  const zhuyin = [{ key: 'ˇ', code: 'Digit3' }, { key: 'ㄜ', code: 'KeyK' }]
  for (const [keys, pos] of [
    [[{ key: 'J', code: 'KeyJ' }], 4],
    [[{ key: 'ㄨ', code: 'KeyJ' }], 4],
    [[{ key: 'Process', code: 'KeyJ' }], 4],
    [zhuyin, 0],
    [[{ key: 'j', code: 'KeyC' }], 4],
    [[{ key: 'h', code: 'KeyJ' }], 3],
    [[{ key: 'J', code: 'KeyJ', shiftKey: true }], 3]
  ]) {
    const g = launch()
    for (const { key, ...options } of keys) g.press(key, options)
    assert.equal(g.state('pos'), pos, JSON.stringify(keys))
  }
})

test('Enter pressed repeatedly on a move button cannot dismiss the result unseen.', () => {
  const g = launch()
  g.press('j'); g.press('j')
  g.advance(20000)
  // Browsers report detail 0 for a click made with Enter or Space.
  g.el.again.onclick({ detail: 0 })
  assert.equal(g.el.result.hidden, false)
  g.advance(1000)
  g.el.again.onclick({ detail: 0 })
  assert.equal(g.el.result.hidden, true)
  g.press('j'); g.advance(20000)
  g.el.again.onclick({ detail: 1 })
  assert.equal(g.el.result.hidden, true)
})

// A finger lands: browsers send touchstart, and add a click only when the page did not cancel it.
function touch(button, cancelable = true) {
  let prevented = false
  button.ontouchstart?.({ cancelable, preventDefault() { prevented = true } })
  return prevented
}

test('Every finger that lands on a game button counts at once, without waiting for a click.', () => {
  const g = launch()
  // Two thumbs that overlap produce no click at all in mobile browsers.
  assert.equal(touch(g.el.numbers.children[1]), true)
  assert.equal(g.state('prefix'), 2)
  touch(g.el.down); touch(g.el.up); touch(g.el.down)
  assert.equal(g.state('steps'), 3)
  assert.equal(g.el.score.textContent, '01')
  // During a scroll the touch cannot be canceled. The click counts instead, so nothing counts twice.
  assert.equal(touch(g.el.down, false), false)
  assert.equal(g.state('steps'), 3)
  g.advance(20000)
  assert.equal(touch(g.el.down), false, 'The page scrolls normally again after the round')
  assert.equal(g.state('steps'), 3)
})

test('Safari is told to leave double taps in the game alone, without canceling touches.', () => {
  const { hero } = launch().el
  assert.equal(typeof hero.ondblclick, 'function')
  assert.equal(hero.ontouchend, undefined, 'Safari would drop quick double taps on the buttons')
})

test('Screen readers hear the start hint and the result, and nothing on each move.', () => {
  const g = launch()
  assert.equal(g.el.hint['aria-live'], 'polite')
  assert.match(html, /id="count" aria-live="off"/)
  assert.match(html, /id="say" role="status"/)
  g.press('j')
  assert.equal(g.el.hint['aria-live'], 'off')
  g.press('j')
  assert.equal(g.el.say.textContent, '')
  g.advance(20000)
  assert.equal(g.el.say.textContent, 'Time’s up. 1 gem. 2 moves · best 1')
  g.el.lang.click()
  assert.equal(g.el.say.textContent, '時間到。1 顆寶石。2 次移動 · 最佳 1')
  g.el.again.click()
  assert.equal(g.el.say.textContent, '')
  assert.equal(g.el.hint['aria-live'], 'polite')
})

test('Number, language and score controls are named in both languages.', () => {
  const g = launch()
  const names = () => [g.el.numbers.children[0], g.el.numbers.children[2], g.el.lang, g.el.manual].map(b => b['aria-label'])
  assert.deepEqual(names(), ['1 line', '3 lines', '繁中 (Traditional Chinese)', 'Score text'])
  g.el.lang.click()
  assert.deepEqual(names(), ['1 行', '3 行', 'EN（切換為英文）', '成績文字'])
})

// These rules were checked in real browsers. This only notices when one is removed by accident.
test('Style rules for touch size, text selection and reduced motion are present.', () => {
  for (const rule of [/#hero\{[^}]*-webkit-user-select:none/,
    /\(pointer:coarse\)[^{]*\{button[^{]*\{min-height:44px/, /orientation:landscape/,
    /prefers-reduced-motion:reduce\)\{button:active\{transform:none/]) assert.match(html, rule)
})

const refuse = name => Object.assign(new Error(name), { name })
function finished(options) {
  const g = launch(options)
  g.press('j'); g.press('j')
  g.advance(20000)
  return g
}

test('On a phone, one tap shares the text with an image that was made before the tap.', async () => {
  const sent = []
  const g = finished({ share: async data => { sent.push(data) } })
  assert.equal(g.el.share.textContent, 'Share score')
  assert.deepEqual(g.effects.image, ['image/png', 1200, 630])
  g.effects.image = null
  const sharing = g.el.share.click()
  assert.equal(sent.length, 1, 'The sheet must open during the tap')
  await sharing
  assert.equal(g.effects.image, null)
  assert.ok(sent[0].text.endsWith(fixture))
  assert.deepEqual([sent[0].files[0].name, sent[0].files[0].type], ['NeoQuest-2026-12-31-1.png', 'image/png'])
  assert.equal(g.effects.clipboard, undefined)
  g.el.lang.click()
  assert.equal(g.el.share.textContent, '分享成績')

  const plain = finished({ files: false, share: async data => { sent.push(data) } })
  await plain.el.share.click()
  assert.equal(sent[1].files, undefined)
  assert.equal(finished({ phone: false, share: async () => {} }).el.share.textContent, 'Copy score')
  assert.equal(finished().el.share.textContent, 'Copy score')
})

test('Private addresses never reach the share sheet.', async () => {
  let sent
  const g = finished({ href: 'http://192.168.1.2/private/?route=2026-12-31&key=hidden', share: async data => { sent = data } })
  await g.el.share.click()
  assert.ok(sent.text.endsWith('https://github.com/Sheng-wei-Tsai/neoquest.nvim'))
  assert.deepEqual(Object.keys(sent).sort(), ['files', 'text'])
  assert.doesNotMatch(sent.text + sent.files[0].name, /192|private|hidden/)
})

test('Closing the share sheet is silent and the button works again.', async () => {
  let opened = 0
  const g = finished({ share: async () => { opened++; throw refuse('AbortError') } })
  await g.el.share.click()
  assert.equal(g.el.msg.textContent, '')
  assert.equal(g.el.manual.hidden, true)
  assert.equal(g.effects.clipboard, undefined)
  await g.el.share.click()
  assert.equal(opened, 2)
})

test('A refused share copies instead. If copying is refused too, the text is shown.', async () => {
  const share = async () => { throw refuse('NotAllowedError') }
  const g = finished({ share })
  await g.el.share.click()
  assert.ok(g.effects.clipboard.endsWith(fixture))
  assert.equal(g.el.msg.textContent, 'Copied')
  const blocked = finished({ share, denyCopy: true })
  await blocked.el.share.click()
  assert.equal(blocked.el.manual.hidden, false)
  assert.ok(blocked.el.manual.value.endsWith(fixture))
})

test('A double tap opens one sheet, and a late refusal leaves the new round alone.', async () => {
  const pending = []
  const g = finished({ share: () => new Promise((resolve, reject) => pending.push(reject)) })
  const first = g.el.share.click()
  await g.el.share.click()
  assert.equal(pending.length, 1)
  g.el.again.click()
  pending[0](refuse('NotAllowedError'))
  await first
  assert.equal(g.el.msg.textContent, '')
  assert.equal(g.el.manual.hidden, true)
  assert.equal(g.effects.clipboard, undefined)
  g.press('j'); g.advance(20000)
  g.el.share.click()
  assert.equal(pending.length, 2, 'An unanswered sheet from the last round must not block this one')
})

test('On an iPhone, saving opens the sheet that can put the picture in Photos.', async () => {
  for (const device of [{ platform: 'iPhone' }, { platform: 'MacIntel', maxTouchPoints: 5 }]) {
    let sent
    const g = finished({ device, share: async data => { sent = data } })
    await g.el.save.click()
    assert.deepEqual(Object.keys(sent), ['files'])
    assert.equal(g.effects.download, undefined)
  }
  const refused = finished({ device: { platform: 'iPhone' }, share: async () => { throw refuse('NotAllowedError') } })
  await refused.el.save.click()
  assert.equal(refused.effects.download, 'NeoQuest-2026-12-31-1.png')
  const android = finished({ device: { platform: 'Linux armv81' }, share: async () => assert.fail('No sheet') })
  await android.el.save.click()
  assert.equal(android.effects.download, 'NeoQuest-2026-12-31-1.png')
})

test('A shared link opens its own route on a later day, and shares that route again.', async () => {
  const today = '2027-01-05T09:00:00Z'
  const publicDemo = fixture.split('?')[0]
  function open(href) {
    const g = launch({ href, today })
    const targets = []
    for (let i = 0; i < 12; i++) {
      targets.push(g.state('target'))
      const delta = g.state('target - pos')
      g.press(String(Math.abs(delta)))
      g.press(delta > 0 ? 'j' : 'k')
    }
    return { g, targets }
  }
  const daily = open(publicDemo)
  assert.equal(daily.g.el.route.textContent, 'Route / 2027-01-05 UTC')
  const shared = open(fixture)
  assert.equal(shared.g.el.route.textContent, 'Route / 2026-12-31 UTC')
  assert.notDeepEqual(shared.targets, daily.targets)
  shared.g.advance(20000)
  await shared.g.el.share.click()
  assert.ok(shared.g.effects.clipboard.endsWith(fixture))
  assert.deepEqual(open(shared.g.effects.clipboard.match(/https:\S+$/)[0]).targets, shared.targets)
  // A date that does not exist falls back to today.
  assert.equal(open(publicDemo + '?route=2026-02-30').g.state('date'), '2027-01-05')
})

// Preview apps read the HTML as it was sent and run no scripts.
const head = html.split('</head>')[0]
const tags = {}
for (const [, name, content] of head.matchAll(/<meta (?:name|property)="([^"]+)" content="([^"]*)">/g)) {
  assert.ok(!(name in tags), 'Duplicate tag: ' + name)
  tags[name] = content
}

test('A pasted link has a title, a sentence and a large picture with a text alternative.', () => {
  for (const name of ['og:title', 'og:description', 'og:image:alt']) assert.ok(tags[name], name)
  assert.equal(tags['og:type'], 'website')
  assert.equal(tags['twitter:card'], 'summary_large_image')
  const png = readFileSync(join(__dirname, '..', 'cover.png'))
  assert.equal(png.toString('latin1', 1, 4), 'PNG')
  assert.deepEqual([tags['og:image:width'], tags['og:image:height']], ['1200', '630'])
  assert.deepEqual([png.readUInt32BE(16), png.readUInt32BE(20)], [1200, 630])
})

test('The picture address is the public address used for sharing. No tag replaces the shared link.', () => {
  const publicDemo = scripts[0][1].match(/publicDemo='([^']+)'/)[1]
  assert.equal(tags['og:image'], publicDemo + 'cover.png')
  // Some apps open og:url or the canonical link instead of the shared one, which would lose the route.
  assert.doesNotMatch(html, /og:url|rel=["']?canonical/i)
})
