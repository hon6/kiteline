// 音视频播放窗口：地址 player.html?t=<令牌>&key=<会话>&path=<路径>[&cwd=][&name=][&size=][&lang=en]
// 视频：系统自带的控制条（进度、音量、全屏）+ 下面一排倍速、旋转（拍歪了的视频）、全屏；键盘 空格 播放 / 暂停、← → 快退快进 5 秒、F 全屏、R 旋转
(function () {
  var q = new URLSearchParams(location.search)
  var en = q.get('lang') === 'en'
  var T = function (zh, enText) { return en ? enText : zh }
  var path = q.get('path') || ''
  var name = q.get('name') || path.split(/[\\/]/).pop()
  var ext = (name.split('.').pop() || '').toLowerCase()
  var audio = ['mp3', 'm4a', 'aac', 'wav', 'flac', 'ogg', 'opus', 'aiff', 'aif', 'amr', 'wma', 'caf'].indexOf(ext) >= 0
  var params = new URLSearchParams()
  ;['t', 'key', 'path', 'cwd'].forEach(function (k) { if (q.get(k)) params.set(k, q.get(k)) })
  var size = Number(q.get('size') || 0)
  var sizeText = size >= 1048576 ? (size / 1048576).toFixed(1) + ' MB' : size >= 1024 ? Math.round(size / 1024) + ' KB' : size ? size + ' B' : ''

  document.title = name
  document.getElementById('name').textContent = name
  document.getElementById('sub').textContent = [ext.toUpperCase(), sizeText, path].filter(Boolean).join(' · ')
  document.getElementById('download').textContent = T('下载', 'Download')
  document.getElementById('download').href = '/api/download?attach=1&' + params.toString()
  document.getElementById('download').setAttribute('download', name)
  document.getElementById('speedLabel').textContent = T('倍速', 'Speed')
  document.getElementById('rotate').textContent = T('旋转', 'Rotate')
  document.getElementById('full').textContent = T('全屏', 'Full screen')

  var stage = document.getElementById('stage')
  var media = document.createElement(audio ? 'audio' : 'video')
  media.controls = true
  media.autoplay = true
  media.preload = 'metadata'
  media.src = '/api/stream?' + params.toString()
  stage.appendChild(media)
  if (audio) { stage.classList.add('audio'); document.getElementById('rotate').style.display = 'none'; document.getElementById('full').style.display = 'none' }

  var speeds = [0.5, 0.75, 1, 1.25, 1.5, 2]
  var group = document.getElementById('speeds')
  speeds.forEach(function (rate) {
    var b = document.createElement('button')
    b.textContent = rate + 'x'
    b.onclick = function () { media.playbackRate = rate; mark() }
    group.appendChild(b)
  })
  function mark() {
    Array.prototype.forEach.call(group.children, function (b, i) { b.classList.toggle('on', speeds[i] === media.playbackRate) })
  }
  media.addEventListener('ratechange', mark)
  mark()

  // 旋转：转 90° 时把画面按舞台的宽高对调后放进去
  var turns = 0
  function layout() {
    if (audio) return
    var odd = turns % 2 === 1
    var w = stage.clientWidth, h = stage.clientHeight
    media.style.maxWidth = (odd ? h : w) + 'px'
    media.style.maxHeight = (odd ? w : h) + 'px'
    media.style.transform = 'rotate(' + turns * 90 + 'deg)'
  }
  document.getElementById('rotate').onclick = function () { turns = (turns + 1) % 4; layout() }
  window.addEventListener('resize', layout)
  layout()

  function full() {
    if (document.fullscreenElement) document.exitFullscreen()
    else (audio ? document.documentElement : stage).requestFullscreen().then(layout, function () {})
  }
  document.getElementById('full').onclick = full
  document.addEventListener('fullscreenchange', function () { setTimeout(layout, 50) })

  media.addEventListener('error', function () {
    var div = document.createElement('div')
    div.className = 'error'
    div.textContent = T('无法播放这个文件，可以点右上角「下载」后用其他程序打开', 'This file can’t be played here. Download it and open it in another app.')
    stage.appendChild(div)
  })

  document.addEventListener('keydown', function (e) {
    if (e.target && /input|textarea/i.test(e.target.tagName)) return
    if (e.key === ' ') { e.preventDefault(); media.paused ? media.play() : media.pause() }
    else if (e.key === 'ArrowLeft') media.currentTime = Math.max(0, media.currentTime - 5)
    else if (e.key === 'ArrowRight') media.currentTime = Math.min(media.duration || 0, media.currentTime + 5)
    else if (e.key === 'f' || e.key === 'F') full()
    else if (e.key === 'r' || e.key === 'R') { turns = (turns + 1) % 4; layout() }
  })
})()
