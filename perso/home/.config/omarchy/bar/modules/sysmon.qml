import QtQuick
import Quickshell
import Quickshell.Io

// Moniteur système pour la barre Omarchy : équivalent des applets Cinnamon
// sysmonitor@orcus et disk-read-and-write-speed@cardsurf modifiés (style « moderne »).
// Données : ~/.local/bin/omarchy-sysmon-feed (une ligne JSON par seconde).
// Réglages possibles dans shell.json : "graphs" (liste ordonnée), "graphWidth", "interval".
Item {
  id: root

  property var bar
  property string moduleName
  property var settings

  function setting(name, fallback) {
    var v = settings ? settings[name] : undefined
    return v === undefined || v === null ? fallback : v
  }

  readonly property var graphs: setting("graphs", ["cpu", "mem", "swap", "net", "load", "temp", "fan", "disk"])
  readonly property int graphWidth: setting("graphWidth", 40)
  readonly property int spacing: 3
  readonly property int barHeight: bar ? bar.barSize : 26
  readonly property color cardColor: Qt.rgba(0.5, 0.5, 0.5, 0.16)
  readonly property color labelColor: bar ? bar.foreground : Qt.rgba(1, 1, 1, 0.92)
  readonly property string fontFamily: bar ? bar.fontFamily : "monospace"

  // Palette reprise des applets Cinnamon
  readonly property var specs: ({
    cpu:  { kind: "stack", colors: ["#60a5fa", "#93c5fd", "#a78bfa", "#f472b6"] },
    mem:  { kind: "stack", colors: ["#34d399", Qt.rgba(52 / 255, 211 / 255, 153 / 255, 0.35)] },
    swap: { kind: "stack", colors: ["#fbbf24"] },
    net:  { kind: "mirror", colors: ["#22d3ee", "#fb923c"], minScale: 1024 },
    load: { kind: "line", colors: ["#f87171"] },
    temp: { kind: "line", colors: ["#fb7185"], heat: true },
    fan:  { kind: "line", colors: ["#2dd4bf"], minScale: 5000 },
    disk: { kind: "mirror", colors: ["#22d3ee", "#fb923c"], minScale: 1024 }
  })

  property var last: null
  property var history: ({})
  property int tick: 0

  implicitWidth: row.implicitWidth + 4
  implicitHeight: barHeight

  function human(bytes) {
    var u = ["o", "k", "M", "G"]
    var i = 0
    while (bytes >= 1000 && i < u.length - 1) { bytes /= 1000; i++ }
    return (bytes >= 10 || i === 0 ? Math.round(bytes) : bytes.toFixed(1)) + u[i]
  }

  function gib(kib) { return (kib / 1048576).toFixed(1) + " Gio" }

  // Échantillons par graphe : tableau de tableaux de valeurs
  function samplesFor(name, d) {
    switch (name) {
    case "cpu": return [d.cpu.user, d.cpu.nice, d.cpu.system, d.cpu.iowait]
    case "mem": return [d.mem.used, d.mem.cache]
    case "swap": return [d.mem.swap]
    case "net": return [d.net.rx, d.net.tx]
    case "load": return [d.load[0]]
    case "temp": return [d.temp === null ? 0 : d.temp]
    case "fan": return [d.fan === null ? 0 : d.fan]
    case "disk": return [d.disk.read, d.disk.write]
    }
    return [0]
  }

  function valueText(name) {
    var d = last
    if (!d) return ""
    switch (name) {
    case "cpu": return Math.round((d.cpu.user + d.cpu.nice + d.cpu.system + d.cpu.iowait) * 100) + "%"
    case "mem": return Math.round(d.mem.used * 100) + "%"
    case "swap": return Math.round(d.mem.swap * 100) + "%"
    case "net": return human(d.net.rx + d.net.tx)
    case "load": return d.load[0].toFixed(1)
    case "temp": return d.temp === null ? "—" : Math.round(d.temp) + "°"
    case "fan": return d.fan === null ? "—" : (d.fan / 1000).toFixed(1) + "k"
    case "disk": return human(d.disk.read + d.disk.write)
    }
    return ""
  }

  function tooltipFor(name) {
    var d = last
    if (!d) return ""
    function pct(v) { return (v * 100).toFixed(0) + " %" }
    switch (name) {
    case "cpu":
      return "Processeur  " + pct(d.cpu.user + d.cpu.nice + d.cpu.system + d.cpu.iowait)
        + "\nutilisateur " + pct(d.cpu.user) + "  ·  nice " + pct(d.cpu.nice)
        + "\nsystème " + pct(d.cpu.system) + "  ·  attente E/S " + pct(d.cpu.iowait)
    case "mem":
      return "Mémoire  " + gib(d.mem.usedKiB) + " / " + gib(d.mem.totalKiB) + " (" + pct(d.mem.used) + ")"
        + "\ncache " + pct(d.mem.cache)
    case "swap":
      return "Swap  " + gib(d.mem.swapUsedKiB) + " / " + gib(d.mem.swapTotalKiB) + " (" + pct(d.mem.swap) + ")"
    case "net":
      return "Réseau\n↓ reçu " + human(d.net.rx) + "/s\n↑ envoyé " + human(d.net.tx) + "/s"
    case "load":
      return "Charge (" + d.ncpu + " cœurs)\n1 min " + d.load[0].toFixed(2)
        + "  ·  5 min " + d.load[1].toFixed(2) + "  ·  15 min " + d.load[2].toFixed(2)
    case "temp":
      return "Température processeur  " + (d.temp === null ? "indisponible" : d.temp.toFixed(0) + " °C")
    case "fan":
      return "Ventilateur  " + (d.fan === null ? "indisponible" : d.fan + " tr/min")
    case "disk":
      return "Disque\nlecture " + human(d.disk.read) + "/s\nécriture " + human(d.disk.write) + "/s"
    }
    return ""
  }

  function ingest(line) {
    var d
    try { d = JSON.parse(line) } catch (e) { return }
    var h = history
    for (var i = 0; i < graphs.length; i++) {
      var name = graphs[i]
      var arr = h[name] || []
      arr.push(samplesFor(name, d))
      while (arr.length > graphWidth) arr.shift()
      h[name] = arr
    }
    history = h
    last = d
    tick++
  }

  Process {
    id: feed
    command: [Quickshell.env("HOME") + "/.local/bin/omarchy-sysmon-feed", String(root.setting("interval", 1))]
    running: true
    stdout: SplitParser { onRead: function(line) { root.ingest(line) } }
    onExited: restartTimer.start()
  }

  Timer {
    id: restartTimer
    interval: 5000
    onTriggered: feed.running = true
  }

  Row {
    id: row
    anchors.centerIn: parent
    spacing: root.spacing

    Repeater {
      model: root.graphs

      delegate: Item {
        id: card
        required property string modelData
        readonly property var spec: root.specs[modelData] || root.specs.load
        property bool tooltipHovered: mouse.containsMouse

        width: root.graphWidth
        height: root.barHeight - 6

        Rectangle {
          anchors.fill: parent
          radius: 5
          color: root.cardColor
        }

        Canvas {
          id: canvas
          anchors.fill: parent
          property int tick: root.tick
          onTickChanged: requestPaint()
          onPaint: {
            var ctx = getContext("2d")
            ctx.reset()
            var w = width, h = height
            ctx.save()
            ctx.beginPath()
            ctx.roundedRect(0, 0, w, h, 5, 5)
            ctx.clip()
            var data = root.history[card.modelData] || []
            var n = data.length
            if (n > 1) {
              var x0 = w - (n - 1) * (w / (root.graphWidth - 1))
              var dx = w / (root.graphWidth - 1)
              var spec = card.spec
              if (spec.kind === "stack") {
                // couches empilées, dessinées du cumul total vers la base
                var layers = data[0].length
                for (var l = layers - 1; l >= 0; l--) {
                  ctx.beginPath()
                  ctx.moveTo(x0, h)
                  for (var i = 0; i < n; i++) {
                    var s = 0
                    for (var k = 0; k <= l; k++) s += data[i][k]
                    ctx.lineTo(x0 + i * dx, h - Math.min(1, s) * h)
                  }
                  ctx.lineTo(x0 + (n - 1) * dx, h)
                  ctx.closePath()
                  ctx.fillStyle = spec.colors[l]
                  ctx.fill()
                }
              } else if (spec.kind === "mirror") {
                // haut : première série (réception / lecture), bas : seconde (envoi / écriture)
                var mx = spec.minScale || 1
                for (var j = 0; j < n; j++) mx = Math.max(mx, data[j][0], data[j][1])
                var mid = h / 2
                for (var side = 0; side < 2; side++) {
                  ctx.beginPath()
                  ctx.moveTo(x0, mid)
                  for (var a = 0; a < n; a++)
                    ctx.lineTo(x0 + a * dx, mid + (side === 0 ? -1 : 1) * data[a][side] / mx * mid)
                  ctx.lineTo(x0 + (n - 1) * dx, mid)
                  ctx.closePath()
                  ctx.fillStyle = spec.colors[side]
                  ctx.fill()
                }
              } else {
                var lo = 0, hi
                if (card.modelData === "load") {
                  hi = root.last ? root.last.ncpu : 1
                  for (var b = 0; b < n; b++) hi = Math.max(hi, data[b][0])
                } else if (card.modelData === "temp") {
                  lo = 30; hi = 100
                } else {
                  hi = spec.minScale || 1
                  for (var c = 0; c < n; c++) hi = Math.max(hi, data[c][0])
                }
                var color = spec.colors[0]
                if (spec.heat && root.last && root.last.temp !== null) {
                  // dégradé chaleur : vert → jaune → rouge selon la dernière valeur
                  var t = Math.max(0, Math.min(1, (root.last.temp - 40) / 50))
                  color = Qt.hsla((1 - t) * 0.33, 0.85, 0.6, 1)
                }
                ctx.beginPath()
                ctx.moveTo(x0, h)
                for (var e = 0; e < n; e++) {
                  var v = (data[e][0] - lo) / (hi - lo)
                  ctx.lineTo(x0 + e * dx, h - Math.max(0, Math.min(1, v)) * h)
                }
                ctx.lineTo(x0 + (n - 1) * dx, h)
                ctx.closePath()
                ctx.fillStyle = Qt.rgba(color.r, color.g, color.b, 0.45)
                ctx.fill()
                ctx.beginPath()
                for (var f = 0; f < n; f++) {
                  var y = h - Math.max(0, Math.min(1, (data[f][0] - lo) / (hi - lo))) * h
                  if (f === 0) ctx.moveTo(x0, y)
                  else ctx.lineTo(x0 + f * dx, y)
                }
                ctx.strokeStyle = color
                ctx.lineWidth = 1.2
                ctx.stroke()
              }
            }
            ctx.restore()
          }
        }

        Text {
          anchors.right: parent.right
          anchors.rightMargin: 3
          anchors.verticalCenter: parent.verticalCenter
          text: root.tick >= 0 ? root.valueText(card.modelData) : ""
          color: root.labelColor
          style: Text.Outline
          styleColor: Qt.rgba(0, 0, 0, 0.55)
          font.family: root.fontFamily
          font.pixelSize: 10
          font.bold: true
        }

        MouseArea {
          id: mouse
          anchors.fill: parent
          hoverEnabled: true
          acceptedButtons: Qt.LeftButton | Qt.RightButton
          cursorShape: Qt.PointingHandCursor
          onContainsMouseChanged: {
            if (!root.bar) return
            if (containsMouse) root.bar.showTooltip(card, root.tooltipFor(card.modelData))
            else root.bar.hideTooltip(card)
          }
          onClicked: function(ev) {
            if (!root.bar) return
            if (ev.button === Qt.RightButton) root.bar.run("omarchy-launch-or-focus-tui btop")
            else root.bar.run("superlight")
          }
        }
      }
    }
  }
}
