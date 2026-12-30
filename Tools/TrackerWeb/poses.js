// Synthetic profiles for interactive examples only. No reference labels are
// sent to the classifier. Each sequence returns 61 raw poses at 30 fps.
function syntheticPoses() {
  const sequence = pose => Array.from({length:61},(_,i)=>{
    const t = (1-Math.cos(Math.PI*i/30))/2
    return [1,-1].flatMap(side=>pose(side,t))
  })
  const curl = sequence((d,t)=>{
    const angle = .2+2.55*t
    return [[35*d,0],[42*d,55],[(42+48*Math.sin(angle))*d,55+48*Math.cos(angle)],
            [23*d,100],[24*d,180],[25*d,260]]
  })
  const lunge = sequence((d,t)=>{
    const y = t*54
    const leg = d===1 ? [[18,100+y],[25+56*t,180-22*t],[30+52*t,260]]
      : [[-18,100+y],[-25+3*t,180+47*t],[-30-65*t,260]]
    return [[30*d,y],[49*d,y+48],[21*d,y+95],...leg]
  })
  const press = sequence((d,t)=>{
    const angle = t*1.4
    const x = 35+55*Math.cos(angle), y = -55*Math.sin(angle)
    return [[35*d,0],[x*d,y],[x*d,y-50],[23*d,100],[27*d,180],[32*d,260]]
  })
  return [curl,lunge,press]
}
if (typeof module !== 'undefined') module.exports = syntheticPoses
