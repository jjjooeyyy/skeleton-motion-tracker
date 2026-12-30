'use strict'
const $ = id => document.getElementById(id)
const svg = $('pose').ownerSVGElement
const sides = [
  {key:'r', base:6, color:'#ffa975', handle:$('right')},
  {key:'l', base:0, color:'#72f0da', handle:$('left')}
]
let initial, fps, active, source, suspectMap = {}
let frames, frame, animation = 0, drag
const edits = new Map()

function line(points, color, width, extra='') {
  return `<polyline points="${points.join(' ')}" stroke="${color}" stroke-width="${width}" fill="none" stroke-linejoin="round" stroke-linecap="round" ${extra}/>`
}

function dot([x,y], radius, color, fill='#112338') {
  return `<circle cx="${x}" cy="${y}" r="${radius}" stroke="${color}" stroke-width="4" fill="${fill}"/>`
}

function draw() {
  const raw = frames[frame]
  const points = raw.map((p,i) => edits.get(i) || p)
  const parts = []
  const neck = points[0].map((v,i) => (v+points[6][i])/2)
  const dx = (points[3][0]+points[9][0])/2-neck[0]
  const dy = (points[3][1]+points[9][1])/2-neck[1]
  const length = Math.hypot(dx,dy) || 1
  const ux = dx/length, uy = dy/length
  // Head is a schematic icon anchored to the shoulders, not a face detection.
  parts.push(dot([neck[0]-48*ux,neck[1]-48*uy],30,'#c1d7e9','#314c65'))
  parts.push(line([points[0],points[6]],'#afc6dc',8),line([points[3],points[9]],'#afc6dc',8))
  const frameSuspect = suspectMap[frame] || []
  for (const {key,base,joint:i,color,handle,enabled} of active) {

    if ($('trail').checked) {
      for (const joint of new Set([...indices(i),base+2])) {
        const trail = frames.slice(0,frame+1).map(f => f[joint]).filter(Boolean)
        if (trail.length > 1) parts.push(line(trail,color,5,'opacity=".32"'))
      }
    }
    if (edits.has(i)) parts.push(line(indices(i).map(j=>raw[j]).filter(Boolean),'white',4,'stroke-dasharray="9 10"'))
    const limb = [2,1,0,3,4,5].map(j => points[base+j]).filter(Boolean)
    if (limb.length > 1) parts.push(line(limb,color,10))
    for (const p of points.slice(base,base+6)) if (p) parts.push(dot(p,9,color))
    if (!enabled || !points[i]) continue
    const [x,y] = points[i]
    handle.setAttribute('cx',x)
    handle.setAttribute('cy',y)
    parts.push(dot(points[i],26,color,color+'33'),dot(points[i],10,color,'white'))
    const isSuspect = frameSuspect.includes(i)
    const degrees = !edits.has(i) && isSuspect ? null : jointAngle(points,i)
    $(key).textContent = degrees == null ? '未知' : degrees+'°'
    $(key+'Ref').textContent = edits.has(i)
      ? '原本 '+(isSuspect ? '未知' : jointAngle(raw,i)+'°')
      : (isSuspect ? '可疑重疊' : '')
  }
  $('pose').innerHTML = parts.join('')
  $('mode').textContent = edits.size ? source+' · 模擬' : source
  $('mode').classList.toggle('edit',!!edits.size)
  $('seek').value = frame
  $('cursor').setAttribute('x',896*frame/(frames.length-1))
  $('time').textContent = (frame/fps).toFixed(2)+' / '+((frames.length-1)/fps).toFixed(2)+'s'
}

function pause() {
  cancelAnimationFrame(animation)
  animation = 0
  $('play').textContent = '▶ 播放'
}

function seek(index) {
  edits.clear()
  drag = null
  frame = index
  draw()
}

function move(i,x,y) {
  pause()
  edits.set(i,[Math.max(365,Math.min(915,x)),Math.max(55,Math.min(645,y))])
  draw()
}

function chartSegments(joint) {
  const segments = []
  let segment = []
  frames.forEach((f, j) => {
    const blocked = (suspectMap[j] || []).includes(joint)
    const angle = blocked ? null : jointAngle(f, joint)
    if (angle == null) {
      if (segment.length > 1) segments.push(segment)
      segment = []
    } else {
      segment.push([896*j/(frames.length-1), 4+(180-angle)*.4])
    }
  })
  if (segment.length > 1) segments.push(segment)
  return segments
}

function setup(payload, rate) {
  fps = rate
  const data = Array.isArray(payload) ? payload : payload.frames
  suspectMap = Array.isArray(payload) ? {} : (payload.suspect || {})
  const result = identify(data.map((points,i) => ({points,time:i/fps,lock:1,suspect:suspectMap[i]||[]})))
  if (result.kind === 'unknown') {
    $('activity').textContent = '未能辨識'
    return
  }
  const [name,metric,part] = activities[result.kind]
  $('activity').textContent = '自動辨識 · '+name
  // Fit the full clip with a uniform scale only after classification.
  const points = data.flat().filter(Boolean)
  const xs = points.map(p=>p[0]), ys = points.map(p=>p[1])
  const cx = (Math.min(...xs)+Math.max(...xs))/2
  const bottom = Math.max(...ys)
  const scale = Math.min(462/(Math.max(...xs)-Math.min(...xs)),535/(bottom-Math.min(...ys)))
  frames = data.map(f=>f.map(p=>p?[640+(p[0]-cx)*scale,625+(p[1]-bottom)*scale]:null))
  initial = frame = Math.floor(frames.length*.6)
  $('seek').max = frames.length-1
  active = sides.map(side=>({...side,joint:side.base+metric,enabled:result.sides.has(side.base)}))
  $('chart').innerHTML = active.filter(s=>s.enabled).flatMap(({joint,color}) =>
    chartSegments(joint).map(seg => line(seg,color,3))
  ).join('')+'<rect id="cursor" width="2" height="80" fill="white"/>'
  for (const {handle,joint,key,enabled} of active) {
    const label = (key==='r'?'右':'左')+part
    $(key+'Label').textContent = label
    handle.setAttribute('aria-label',label+'，用方向鍵移動')
    handle.setAttribute('visibility',enabled?'visible':'hidden')
    handle.setAttribute('tabindex',enabled?'0':'-1')
    if (!enabled) continue
    handle.onpointerdown = e => {
      if (drag || e.button !== 0) return
      pause()
      handle.setPointerCapture(e.pointerId)
      drag = e.pointerId
    }
    handle.onpointermove = e => {
      if (drag !== e.pointerId) return
      const p = new DOMPoint(e.clientX,e.clientY).matrixTransform(svg.getScreenCTM().inverse())
      move(joint,p.x,p.y)
    }
    handle.onlostpointercapture = e => {
      if (drag === e.pointerId) drag = null
    }
    handle.onkeydown = e => {
      const delta = {ArrowLeft:[-5,0],ArrowRight:[5,0],ArrowUp:[0,-5],ArrowDown:[0,5]}[e.key]
      if (!delta) return
      e.preventDefault()
      const [x,y] = edits.get(joint) || frames[frame][joint]
      move(joint,x+delta[0],y+delta[1])
    }
  }
  $('trail').onchange = draw
  $('seek').oninput = () => { pause(); seek(+$('seek').value) }
  $('reset').onclick = () => { pause(); $('trail').checked = true; seek(initial) }
  $('play').onclick = () => {
    if (animation) return pause()
    seek(frame === frames.length-1 ? 0 : frame)
    const start = performance.now()-frame*1000/fps
    $('play').textContent = 'Ⅱ 暫停'
    function tick(now) {
      const index = Math.max(0,Math.floor((now-start)*fps/1000))
      if (index >= frames.length-1) { pause(); seek(frames.length-1); return }
      if (index !== frame) seek(index)
      animation = requestAnimationFrame(tick)
    }
    animation = requestAnimationFrame(tick)
  }
  draw()
  $('play').disabled = $('seek').disabled = false
}

const clips = [
  ['./squat.json',25], ['./second.json',30], ['./sixth.json',30000/1001],
  ['./fourth.json',30000/1001], ['./fifth.json',30], ['./third.json',30000/1001]
]
function renderPicker(activeIndex) {
  const picker = $('clips')
  if (!picker) return
  if (!picker.childElementCount) {
    clips.forEach((_, i) => {
      const btn = document.createElement('button')
      btn.type = 'button'
      btn.textContent = '樣本 ' + (i + 1)
      btn.onclick = () => loadClip(i)
      picker.appendChild(btn)
    })
  }
  Array.from(picker.children).forEach((btn, i) => {
    btn.classList.toggle('current', i === activeIndex)
    btn.setAttribute('aria-pressed', i === activeIndex ? 'true' : 'false')
  })
}
async function loadClip(index) {
  pause()
  edits.clear()
  drag = null
  suspectMap = {}
  renderPicker(index)
  $('activity').textContent = '辨識中…'
  $('mode').textContent = ''
  $('pose').replaceChildren()
  $('chart').replaceChildren()
  $('time').textContent = ''
  for (const {key,handle} of sides) {
    handle.setAttribute('visibility','hidden')
    handle.blur()
    $(key).textContent = '未知'
    $(key+'Ref').textContent = $(key+'Label').textContent = ''
  }
  for (const id of ['next','play','reset','seek','trail']) $(id).disabled = true
  $('trail').checked = true
  $('seek').value = 0
  const [input,rate] = clips[index]
  source = Array.isArray(input) ? '合成骨架' : '實片追蹤'
  try {
    const data = Array.isArray(input) ? input : await (await fetch(input)).json()
    setup(data,rate)
    if (!$('play').disabled) $('reset').disabled = $('trail').disabled = false
  } catch {
    $('activity').textContent = '載入失敗'
  }
  $('next').disabled = false
  $('next').onclick = () => loadClip((index+1)%clips.length)
}
loadClip(0)
