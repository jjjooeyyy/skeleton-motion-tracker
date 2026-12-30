'use strict'
const $ = id => document.getElementById(id)
const svg = $('pose').ownerSVGElement
const sides = [
  {key:'r', knee:10, color:'#ffa975', handle:$('right')},
  {key:'l', knee:4, color:'#72f0da', handle:$('left')}
]
const initial = 135
let frames, frame = initial, animation = 0, drag
const edits = new Map()

function angle(points, i) {
  const [x,y] = points[i]
  const direction = ([a,b]) => Math.atan2(b-y,a-x)
  const a = points[i-1], b = points[i+1]
  if ([a,b].some(([u,v]) => u === x && v === y)) return null
  return Math.round(Math.acos(Math.cos(direction(a)-direction(b))) * 180 / Math.PI)
}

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
  // Head is a schematic icon anchored to the shoulders, not a face detection.
  parts.push(dot([neck[0],neck[1]-48],30,'#c1d7e9','#314c65'))
  parts.push(line([points[0],points[6]],'#afc6dc',8),line([points[3],points[9]],'#afc6dc',8))
  for (const {key,knee:i,color,handle} of sides) {
    const base = i-4
    if ($('trail').checked) {
      for (const joint of [i,i-1,base+2]) {
        parts.push(line(frames.slice(0,frame+1).map(f => f[joint]),color,5,'opacity=".32"'))
      }
    }
    if (edits.has(i)) parts.push(line(raw.slice(i-1,i+2),'white',4,'stroke-dasharray="9 10"'))
    parts.push(line([2,1,0,3,4,5].map(j => points[base+j]),color,10))
    for (const p of points.slice(base,base+6)) parts.push(dot(p,9,color))
    const [x,y] = points[i]
    handle.setAttribute('cx',x)
    handle.setAttribute('cy',y)
    parts.push(dot(points[i],26,color,color+'33'),dot(points[i],10,color,'white'))
    const degrees = angle(points,i)
    $(key).textContent = degrees == null ? '未知' : degrees+'°'
    $(key+'Ref').textContent = edits.has(i) ? '原本 '+angle(raw,i)+'°' : ''
  }
  $('pose').innerHTML = parts.join('')
  $('mode').textContent = edits.size ? '模擬 · 虛線為原位' : '實片追蹤'
  $('mode').classList.toggle('edit',!!edits.size)
  $('seek').value = frame
  $('cursor').setAttribute('x',frame*4)
  $('time').textContent = (frame/25).toFixed(2)+' / 8.96s'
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
  edits.set(i,[Math.max(365,Math.min(915,x)),Math.max(265,Math.min(645,y))])
  draw()
}

function setup(data) {
  frames = data
  $('chart').innerHTML = sides.map(({knee,color}) =>
    line(frames.map((f,j) => [4*j,4+(180-angle(f,knee))*.55]),color,3)
  ).join('')+'<rect id="cursor" width="2" height="80" fill="white"/>'
  for (const {handle,knee} of sides) {
    handle.onpointerdown = e => {
      if (drag || e.button !== 0) return
      pause()
      handle.setPointerCapture(e.pointerId)
      drag = e.pointerId
    }
    handle.onpointermove = e => {
      if (drag !== e.pointerId) return
      const p = new DOMPoint(e.clientX,e.clientY).matrixTransform(svg.getScreenCTM().inverse())
      move(knee,p.x,p.y)
    }
    handle.onlostpointercapture = e => {
      if (drag === e.pointerId) drag = null
    }
    handle.onkeydown = e => {
      const delta = {ArrowLeft:[-5,0],ArrowRight:[5,0],ArrowUp:[0,-5],ArrowDown:[0,5]}[e.key]
      if (!delta) return
      e.preventDefault()
      const [x,y] = edits.get(knee) || frames[frame][knee]
      move(knee,x+delta[0],y+delta[1])
    }
  }
  $('trail').onchange = draw
  $('seek').oninput = () => { pause(); seek(+$('seek').value) }
  $('reset').onclick = () => { pause(); $('trail').checked = true; seek(initial) }
  $('play').onclick = () => {
    if (animation) return pause()
    seek(frame === frames.length-1 ? 0 : frame)
    const start = performance.now()-frame*40
    $('play').textContent = 'Ⅱ 暫停'
    function tick(now) {
      const index = Math.max(0,Math.floor((now-start)/40))
      if (index >= frames.length-1) { pause(); seek(frames.length-1); return }
      if (index !== frame) seek(index)
      animation = requestAnimationFrame(tick)
    }
    animation = requestAnimationFrame(tick)
  }
  draw()
  $('play').disabled = $('seek').disabled = false
}

fetch('/squat.json').then(response => response.json()).then(setup).catch(() => {
  $('mode').textContent = '載入失敗，請重新整理'
})
