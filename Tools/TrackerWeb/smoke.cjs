// Run with an existing Playwright environment and a short, visible-person clip.
// node Tools/TrackerWeb/smoke.cjs path/to/clip.mp4
const {chromium} = require('playwright')
const assert = require('node:assert/strict')

async function test() {
  const browser = await chromium.launch()
  try {
    const page = await browser.newPage()
    await page.goto('http://127.0.0.1:8765/', {waitUntil:'networkidle'})
    await page.setInputFiles('#file', process.argv[2])
    await page.waitForFunction(() => ready && video.duration >= 2.5)
    await page.fill('#end','90')
    await page.click('#run')
    assert.match(await page.innerText('[role=status]'), /檢查/)
    await page.fill('#start','0.5')
    await page.fill('#end','2.5')
    for (const sport of ['pushUp','squat','bicepCurl']) {
      await page.selectOption('#sport',sport)
      await page.click('#run')
      await page.waitForFunction(() => rows.length && !busy)
      const times = await page.evaluate(() => rows.map(row => row.now))
      assert(times.every(t => t >= .5 && t <= 2.5))
      await page.click('#play')
      await page.waitForFunction(() => video.currentTime > 1 && !video.paused)
      await page.click('#play')
      assert(await page.evaluate(() => {
        const canvas = document.querySelector('#overlay')
        return canvas.getContext('2d').getImageData(0,0,canvas.width,canvas.height).data.some(Boolean)
      }))
      console.log(sport,times.length,times[0],times.at(-1))
      await page.evaluate(() => { video.currentTime = 0 })
      await page.waitForFunction(() => !video.seeking && ['l','r'].every(id =>
        document.getElementById(id).textContent === '未知'))
    }
    await page.setViewportSize({width:375,height:812})
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth),375)
  } finally {
    await browser.close()
  }
}
test().catch(error => { console.error(error); process.exitCode = 1 })
