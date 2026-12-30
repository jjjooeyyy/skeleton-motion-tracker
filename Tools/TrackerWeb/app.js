'use strict'
const $ = id => document.getElementById(id)
const video = document.querySelector('video')
const statusLine = document.querySelector('[role=status]')
const progress = document.querySelector('progress')
const edges = [[0,1],[1,2],[0,3],[3,4],[4,5],[6,7],[7,8],[6,9],[9,10],[10,11],[0,6],[3,9],[12,13],[13,14]]
const colors = ['#006d69','#b24516']
let rows = [], file, ready = false, busy = false, replay = false

function measure(row, base) {
  const [a,b,c] = [base-1,base,base+1].map(i => row.points[i])
  if (!a || !b || !c || row.suspectBends.includes(b.name)) return null
  const direction = p => Math.atan2((p.y-b.y)*row.height,(p.x-b.x)*row.width)
  if ([a,c].some(p => p.x === b.x && p.y === b.y)) return null
  return Math.round(Math.acos(Math.cos(direction(a)-direction(c))) * 180 / Math.PI)
}

function prepare(data) {
  for (const row of data) {
    row.points = []
    for (const p of row.joints) if (p.visible) row.points[p.id] = p
  }
  const auto = $('sport').value === 'auto'
  const result = auto ? identify(data.map(row => ({
    time:row.now, lock:row.lock,
    points:row.points.map(p => [p.x*row.width,p.y*row.height]),
    suspect:row.joints.filter(p => row.suspectBends.includes(p.name)).map(p => p.id)
  }))) : {kind:$('sport').value}
  const name = {squat:'深蹲',pushUp:'掌上壓',bicepCurl:'彎舉'}[result.kind]
  $('activity').textContent = name ? (auto ? '自動辨識 · ' : '手動 · ')+name : '未能辨識'
  const knee = result.kind === 'squat'
  if (name) $('curve').textContent = $('joint').textContent = knee ? '膝關節角度' : '手肘角度'
  for (const row of data) {
    row.angles = [0,6].map(side => !name || (auto && !result.sides.has(side))
      ? null : measure(row,side+(knee ? 4 : 1)))
  }
  return data
}

function graph(t) {
  const canvas = $('plot'), ctx = canvas.getContext('2d')
  const x = time => time / video.duration * canvas.width
  ctx.clearRect(0,0,1200,150)
  if (!ready) return
  ctx.fillStyle = '#e0edf2'
  ctx.fillRect(x(+$('start').value),0,x(+$('end').value - $('start').value),150)
  colors.forEach((color,i) => {
    ctx.strokeStyle = color
    ctx.lineWidth = 4
    ctx.beginPath()
    let last
    for (const row of rows) {
      const angle = row.angles[i]
      if (angle === null) { last = null; continue }
      if (last && row.lock === last.lock && row.now-last.now < .25)
        ctx.lineTo(x(row.now),145-angle*140/180)
      else ctx.moveTo(x(row.now),145-angle*140/180)
      last = row
    }
    ctx.stroke()
  })
  ctx.fillStyle = '#152942'
  ctx.fillRect(x(t),0,3,150)
}

function draw(t = video.currentTime) {
  $('seek').value = t
  $('clock').textContent = t.toFixed(2)+' / '+(ready ? video.duration.toFixed(2) : '0.00')+' 秒'
  graph(t)
  const canvas = $('overlay'), ctx = canvas.getContext('2d')
  ctx.clearRect(0,0,canvas.width,canvas.height)
  let row
  if (rows.length && t >= +$('start').value && t <= +$('end').value) {
    for (const item of rows) {
      if (item.now > t+.0001) break
      row = item
    }
    if (row && t-row.now > .25) row = undefined
  }
  ;['l','r'].forEach((id,i) => {
    const angle = row?.angles[i]
    $(id).textContent = angle == null ? '未知' : angle+'°'
  })
  if (!row || !$('bones').checked) return
  const xy = p => [p.x*canvas.width,p.y*canvas.height]
  ctx.lineWidth = Math.max(2,canvas.width/260)
  ctx.shadowColor = '#102137'
  ctx.shadowBlur = ctx.lineWidth
  for (const [a,b] of edges) {
    if (!row.points[a] || !row.points[b]) continue
    ctx.strokeStyle = a < 6 ? '#75ffed' : '#ffb58d'
    ctx.beginPath()
    ctx.moveTo(...xy(row.points[a]))
    ctx.lineTo(...xy(row.points[b]))
    ctx.stroke()
  }
  ctx.fillStyle = 'white'
  row.points.forEach(p => {
    ctx.beginPath()
    ctx.arc(...xy(p),ctx.lineWidth*1.35,0,2*Math.PI)
    ctx.fill()
  })
}

function controls() {
  for (const id of ['pick','replace','file','sport']) $(id).disabled = busy
  for (const id of ['start','end','run']) $(id).disabled = busy || !ready
  $('play').disabled = $('seek').disabled = !ready
  progress.hidden = !busy
}
function reset(message) {
  rows = []
  replay = false
  statusLine.textContent = message
  $('stats').textContent = '分析後可查看追蹤幀數及角度範圍。'
  $('joint').textContent = $('curve').textContent = '關節角度'
  $('activity').textContent = busy ? '辨識中…' : '等待分析'
  controls()
  draw()
}
$('pick').onclick = $('replace').onclick = () => $('file').click()
$('file').onchange = e => {
  const next = e.target.files[0]
  if (!next) return
  e.target.value = ''
  video.pause()
  URL.revokeObjectURL(video.src)
  video.removeAttribute('src')
  video.load()
  ready = false
  video.hidden = true
  $('intro').hidden = false
  file = next
  $('name').textContent = file.name
  if (file.size > 512*1024**2 || !/\.(mp4|mov)$/i.test(file.name))
    return reset('請揀 512 MiB 以內嘅 MP4 或 MOV。')
  reset('正在讀取影片…')
  video.src = URL.createObjectURL(file)
}
video.onerror = () => {
  ready = false
  video.hidden = true
  $('intro').hidden = false
  reset('無法播放。請試用 H.264 MP4。')
}
video.onloadedmetadata = () => {
  if (!video.videoWidth || !Number.isFinite(video.duration)) return video.onerror()
  ready = true
  video.hidden = false
  $('intro').hidden = true
  $('overlay').width = video.videoWidth
  $('overlay').height = video.videoHeight
  $('seek').max = video.duration
  $('start').value = 0
  $('end').value = Math.min(60,Math.floor(video.duration*100)/100)
  reset('設定起止時間，每次最多 60 秒。')
}
for (const id of ['start','end','sport']) $(id).oninput = () => {
  video.pause()
  reset('設定已更新，請重新分析。')
  if (ready && id !== 'sport') video.currentTime = +$(id).value
}
$('seek').oninput = () => {
  replay = false
  video.currentTime = +$('seek').value
}
$('bones').onchange = video.onseeked = () => draw()
$('play').onclick = () => {
  if (!video.paused) return video.pause()
  replay = rows.length > 0
  if (replay && (video.currentTime < +$('start').value || video.currentTime >= +$('end').value))
    video.currentTime = +$('start').value
  video.play().catch(() => statusLine.textContent = '未能播放，請重試。')
}
let frameRequest
video.onpause = () => {
  if (frameRequest != null) video.cancelVideoFrameCallback(frameRequest)
  frameRequest = null
  $('play').textContent = '▶ 播放'
  draw()
}
video.onplay = () => {
  $('play').textContent = 'Ⅱ 暫停'
  // The playback clock can lag the frame submitted to the compositor.
  function present(_, frame) {
    if (video.paused) return
    if (!video.seeking) draw(frame.mediaTime)
    frameRequest = video.requestVideoFrameCallback(present)
  }
  if (video.requestVideoFrameCallback) frameRequest = video.requestVideoFrameCallback(present)
  function tick() {
    if (video.paused) return
    if (replay && video.currentTime >= +$('end').value) {
      video.pause()
      video.currentTime = +$('end').value
    }
    if (!video.requestVideoFrameCallback) draw()
    requestAnimationFrame(tick)
  }
  tick()
}
$('run').onclick = async () => {
  const start = $('start').valueAsNumber, end = $('end').valueAsNumber
  if (!(start >= 0 && start < end && end <= video.duration && end <= start+60))
    return reset('請檢查起止時間。片段須在影片內，最長 60 秒。')
  video.pause()
  busy = true
  reset('本機正在讀取片段及追蹤關節…')
  try {
    const res = await fetch('/analyze',{method:'POST',body:file,headers:{
      'Content-Type':'application/octet-stream','X-Exercise':$('sport').value,
      'X-Start':start,'X-End':end
    }})
    if (!res.ok) throw Error(({409:'本機正分析另一段影片，請稍後再試。',504:'分析逾時，請縮短片段。'})[res.status] || '無法分析。請縮短片段或改用 H.264 MP4。')
    rows = prepare(await res.json())
    const count = rows.filter(row => row.selectedIndex != null).length
    const ranges = ['左側','右側'].map((label,i) => {
      const values = rows.map(row => row.angles[i]).filter(v => v != null)
      return label+'　'+(values.length ? Math.min(...values)+'° – '+Math.max(...values)+'°' : '未知')
    })
    $('stats').textContent = ['已鎖定人物　'+count+' / '+rows.length+' 幀',...ranges].join('\n')
    statusLine.textContent = count ? '分析完成。按播放重看片段。' : '未鎖定人物。請揀全身清晰入鏡嘅片段。'
    video.currentTime = start
    draw()
  } catch (error) {
    reset(error instanceof TypeError ? '連線失敗，請檢查本機服務。' : error.message)
  } finally {
    busy = false
    controls()
  }
}
