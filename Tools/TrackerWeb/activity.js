'use strict'
const activities = {
  squat:['深蹲',4,'膝'], pushUp:['掌上壓',1,'肘'], bicepCurl:['二頭肌彎舉',1,'肘'],
  lunge:['弓步蹲',4,'膝'], press:['肩推',1,'肘'], jack:['開合跳',0,'肩']
}

// Shoulders use hip–shoulder–elbow. Other joints follow the limb ID order.
function indices(i) { return i%6 === 0 ? [i+3,i,i+1] : [i-1,i,i+1] }

function jointAngle(points,i) {
  const [a,b,c] = indices(i).map(j=>points[j])
  if (!a || !b || !c || [a,c].some(p=>p[0]===b[0] && p[1]===b[1])) return null
  const direction = p => Math.atan2(p[1]-b[1],p[0]-b[0])
  return Math.round(Math.acos(Math.cos(direction(a)-direction(c))) * 180 / Math.PI)
}

// Segment each signal independently. Missing endpoints, suspect bends, gaps
// and lock changes break continuity. Classify only after the whole slice.
function identify(samples) {
  const hits = new Map()
  function add(kind,base) {
    if (!hits.has(kind)) hits.set(kind,new Set())
    hits.get(kind).add(base)
  }
  for (const base of [0,6]) {
    for (const signal of ['legs','push','arms','spread']) {
      let run = [], last
      function finish() {
        if (run.length < 10 || run.at(-1).time-run[0].time < .3) return
        const kind = classify(run,signal)
        if (kind) add(kind,base)
      }
      for (const sample of samples) {
        const value = observation(sample,base,signal)
        if (!value || !last || sample.lock !== last.lock || sample.time <= last.time ||
            sample.time-last.time > .2) {
          finish()
          run = []
        }
        if (value) run.push(value)
        last = sample
      }
      finish()
    }
  }
  if (hits.size !== 1) return {kind:'unknown',sides:new Set()}
  const [kind,sides] = hits.entries().next().value
  return {kind,sides}
}

function observation({points:p,time,lock,suspect=[]},base,signal) {
  if (lock == null) return
  const [s,e,w,h,k,a] = p.slice(base,base+6)
  if (!s || !h) return
  const dx = Math.abs(s[0]-h[0]), dy = h[1]-s[1]
  const torso = Math.hypot(dx,dy)
  if (!torso) return
  const joint = base+(signal==='legs'?4:signal==='spread'?0:1)
  const angle = jointAngle(p,joint)
  if (angle == null || suspect.includes(joint)) return
  if (signal==='push') {
    if (a && a[1]>h[1] && dx>Math.abs(dy)*1.35 && w[1]>s[1] &&
        Math.abs(a[0]-s[0])>1.7*torso && Math.abs(w[1]-a[1])<.65*torso)
      return {time,angle,height:(w[1]-s[1])/torso}
    return
  }
  if (dy<=dx*1.25) return
  if (signal==='arms') {
    return {time,angle,wrist:(s[1]-w[1])/torso,elbow:(s[1]-e[1])/torso,
            offset:Math.abs(e[0]-s[0])/torso}
  }
  const other = 6-base, foot = p[other+5]
  if (!a || !foot || a[1]<=h[1]) return
  const width = Math.abs(a[0]-foot[0])/torso
  if (signal==='spread') {
    const shoulder = p[other], hand = p[other+2]
    if (!shoulder || !hand || !w || !p[other+1] || suspect.includes(base+1) || suspect.includes(other+1)) return
    const rise = (s[1]-w[1])/torso, opposite = (shoulder[1]-hand[1])/torso
    if (Math.abs(rise-opposite)<.55) return {time,angle,width,rise}
    return
  }
  const opposite = jointAngle(p,other+4)
  if (opposite == null || suspect.includes(other+4)) return
  return {time,angle,width,height:(a[1]-h[1])/torso,
          stagger:Math.abs(k[1]-p[other+4][1])/torso,opposite}
}

function classify(run,signal) {
  const n = Math.max(2,Math.ceil(run.length*.1))
  const enough = test => run.filter(test).length>=n
  if (signal==='spread') {
    // Both arms lift as the feet separate, then return together.
    if (enough(v=>v.width>1.35 && v.rise>.3 && v.angle>100) &&
        enough(v=>v.width<.85 && v.rise<-.55 && v.angle<45)) return 'jack'
    return
  }
  const ordered = run.slice().sort((a,b)=>a.angle-b.angle)
  const low = ordered.slice(0,n), high = ordered.slice(-n)
  const mean = (group,key) => group.reduce((sum,v)=>sum+v[key],0)/group.length
  if (low.at(-1).angle>125 || high[0].angle-low.at(-1).angle<30 || high[0].angle<135) return
  if (signal==='arms') {
    if (enough(v=>v.angle<95 && v.wrist>-.25 && v.wrist<.35 && v.elbow<-.32 && v.offset<.42) &&
        enough(v=>v.angle>140 && v.wrist<-.7 && v.elbow<-.32 && v.offset<.42) &&
        !enough(v=>v.elbow>0)) return 'bicepCurl'
    // A single lift into an overhead squat is not a press cycle.
    const rack = v=>v.angle<115 && v.wrist>.05 && v.elbow<.12
    const overhead = v=>v.angle>145 && v.wrist>.82 && v.elbow>.3
    if (enough(rack) && enough(overhead) && !enough(v=>v.wrist<-.35)) {
      const first = run.findIndex(rack), last = run.findLastIndex(rack)
      if (run.slice(first,last).filter(overhead).length>=n) return 'press'
    }
    return
  }
  if (mean(high,'height')-mean(low,'height')<.18) return
  if (signal==='push') return 'pushUp'
  if (mean(low,'width')>1.15 && mean(low,'stagger')>.32) return 'lunge'
  if (mean(low,'width')<1.15 && mean(low,'stagger')<.22 && mean(low,'opposite')<130 &&
      mean(high,'opposite')>135) return 'squat'
}

if (typeof module !== 'undefined') module.exports = identify
