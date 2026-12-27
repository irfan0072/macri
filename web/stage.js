// The try-it stage on the home page: a click zooms like Macri does, the pen draws.
const stage = document.querySelector('.stage')
const world = stage.querySelector('.world')
const pointer = stage.querySelector('.pointer')
const canvas = stage.querySelector('canvas')
const ink = canvas.getContext('2d')
const pen = stage.querySelector('#pen')
const clock = stage.querySelector('#clock')
const calm = matchMedia('(prefers-reduced-motion: reduce)').matches
let zoomed = false, back, touched = false, stroke = null, strokes = []

function place(e) {
  const r = stage.getBoundingClientRect()
  return [(e.clientX - r.left) / r.width, (e.clientY - r.top) / r.height]
}
function reset() {
  clearTimeout(back)
  zoomed = false
  world.style.transform = ''
}
function click(x, y) {
  const ring = document.createElement('i')
  ring.className = 'ring'
  ring.style.left = x * 100 + '%'
  ring.style.top = y * 100 + '%'
  stage.append(ring)
  setTimeout(() => ring.remove(), 650)
  if (zoomed) return reset()
  zoomed = true
  world.style.transformOrigin = x * 100 + '% ' + y * 100 + '%'
  world.style.transform = 'scale(1.9)'
  back = setTimeout(reset, 2600)
}
function paint() {
  const r = stage.getBoundingClientRect(), k = Math.min(2, devicePixelRatio)
  canvas.width = r.width * k
  canvas.height = r.height * k
  ink.lineWidth = Math.max(4, r.width / 190) * k
  ink.lineCap = ink.lineJoin = 'round'
  ink.strokeStyle = '#ff5a55'
  for (const s of strokes) {
    ink.beginPath()
    s.forEach(([x, y], i) => ink[i ? 'lineTo' : 'moveTo'](x * canvas.width, y * canvas.height))
    ink.stroke()
  }
}
function takeOver() {
  if (!touched) { touched = true; pointer.style.opacity = 0; reset() }
}
stage.addEventListener('pointerdown', e => {
  if (e.target.closest('.hud')) return
  takeOver()
  if (pen.getAttribute('aria-pressed') !== 'true') return click(...place(e))
  stage.setPointerCapture(e.pointerId)
  stroke = [place(e)]
  strokes.push(stroke)
})
stage.addEventListener('pointermove', e => { if (stroke) { stroke.push(place(e)); paint() } })
for (const n of ['pointerup', 'pointercancel']) stage.addEventListener(n, () => { stroke = null })
pen.onclick = () => {
  takeOver()
  reset()
  const on = pen.getAttribute('aria-pressed') !== 'true'
  pen.setAttribute('aria-pressed', on)
  stage.classList.toggle('drawing', on)
}
stage.querySelector('#clear').onclick = () => { takeOver(); strokes = []; paint() }
addEventListener('resize', paint)

// Until someone tries it, a pointer shows what a click does.
const targets = [stage.querySelector('.bar i'), stage.querySelector('.chart u:nth-child(5)')]
function spot(el) {
  const r = stage.getBoundingClientRect(), t = el.getBoundingClientRect()
  return [(t.left + t.width / 2 - r.left) / r.width, (t.top + t.height / 2 - r.top) / r.height]
}
let turn = 0, visible = false
new IntersectionObserver(([e]) => { visible = e.isIntersecting }).observe(stage)
function move([x, y]) { pointer.style.translate = x * stage.clientWidth + 'px ' + y * stage.clientHeight + 'px' }
move([.5, .8])
function show() {
  if (touched) return
  if (visible && !document.hidden) {
    const at = spot(targets[turn++ % 2])
    pointer.style.opacity = 1
    move(at)
    setTimeout(() => { if (!touched) { click(...at); pointer.style.opacity = 0 } }, 1000)
  }
  setTimeout(show, 5200)
}
if (calm) pointer.remove()
else setTimeout(show, 900)
const began = Date.now()
setInterval(() => {
  if (document.hidden) return
  const s = Math.floor((Date.now() - began) / 1000)
  clock.textContent = Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0')
}, 1000)

// A large play button on the intro video. Without this script the normal controls still work.
{
  const film = document.querySelector('.film'), video = film.querySelector('video'), play = document.createElement('button');
  play.className = 'play';
  play.type = 'button';
  play.setAttribute('aria-label', 'Play the intro video');
  play.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 3.5v17a1 1 0 0 0 1.5.9l14-8.5a1 1 0 0 0 0-1.8l-14-8.5A1 1 0 0 0 5 3.5z"/></svg>';
  play.onclick = () => { video.play(); video.focus(); };
  video.addEventListener('play', () => { play.hidden = true; });
  film.append(play);
}
