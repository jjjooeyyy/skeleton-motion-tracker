'use strict'
// Inputs are ordered raw observations in pixels. Never bridge a lost lock or
// borrow motion from another side, another clip, or the draggable overlay.
function identify(samples) {
  const hits = new Map()
  for (const base of [0,6]) {
    let run = [], last
    function finish() {
      if (run.length < 10 || run.at(-1).time-run[0].time < .3) return
      // Ignore isolated extremes. Require both flexion and body travel.
      const ordered = run.slice().sort((a,b)=>a.angle-b.angle)
      const n = Math.max(2,Math.ceil(run.length*.1))
      const low = ordered.slice(0,n), high = ordered.slice(-n)
      const mean = group => group.reduce((sum,v)=>sum+v.height,0)/group.length
      if (low.at(-1).angle > 125 || high[0].angle-low.at(-1).angle < 30 || high[0].angle < 135 ||
          mean(high)-mean(low) < .18) return
      const kind = run[0].kind
      if (!hits.has(kind)) hits.set(kind,new Set())
      hits.get(kind).add(base)
    }
    for (const sample of samples) {
      const value = observation(sample,base)
      if (!value || !last || sample.lock !== last.lock || sample.time <= last.time ||
          sample.time-last.time > .2 || value.kind !== run[0]?.kind) {
        finish()
        run = []
      }
      if (value) run.push(value)
      last = sample
    }
    finish()
  }
  if (hits.size !== 1) return {kind:'unknown',sides:new Set()}
  const [kind,sides] = hits.entries().next().value
  return {kind,sides}
}

function observation({points,time,lock,suspect},base) {
  if (lock == null) return
  const [s,e,w,h,k,a] = points.slice(base,base+6)
  if (!s || !h || !a) return
  const dx = Math.abs(s[0]-h[0]), dy = h[1]-s[1]
  const torso = Math.hypot(dx,dy)
  if (!torso || a[1] <= h[1]) return
  let kind, joint, height
  if (dy > dx*1.25 && k) {
    kind = 'squat'
    joint = 4
    height = a[1]-h[1]
  } else if (dx > Math.abs(dy)*1.35 && e && w && w[1] > s[1] &&
             Math.abs(a[0]-s[0]) > 1.7*torso && Math.abs(w[1]-a[1]) < .65*torso) {
    kind = 'pushUp'
    joint = 1
    height = w[1]-s[1]
  } else return
  if (suspect?.includes(base+joint)) return
  const angle = jointAngle(points,base+joint)
  if (angle != null) return {kind,angle,height:height/torso,time}
}

function jointAngle(points,i) {
  const [x,y] = points[i]
  const direction = ([a,b]) => Math.atan2(b-y,a-x)
  const a = points[i-1], b = points[i+1]
  if ([a,b].some(([u,v]) => u === x && v === y)) return null
  return Math.round(Math.acos(Math.cos(direction(a)-direction(b))) * 180 / Math.PI)
}

if (typeof module !== 'undefined') module.exports = identify
