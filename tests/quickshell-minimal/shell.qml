// omarchy-mint — test minimal de quickshell 0.3.1 installé (/opt/omarchy/quickshell/0.3.1).
//
// Repris de la configuration de l'étape 3c bis (mêmes imports : les 13 modules
// Quickshell utilisés par Omarchy v4, même journalisation par console.log).
//
// Aucune fenêtre, aucun panneau, aucun raccourci, aucune notification, aucun
// verrouillage, aucune action sur le bureau. Lecture seule vis-à-vis de Hyprland
// (monitors et focus via l'IPC ; jamais de dispatch).
//
// Signaux écrits dans le journal :
//   QUICKSHELL_MINIMAL_TEST_READY     configuration et modules QML chargés
//   QUICKSHELL_MINIMAL_WAYLAND_READY  écrans Wayland vus par Qt ET monitors Hyprland lus par l'IPC
//   QUICKSHELL_MINIMAL_WAYLAND_TIMEOUT  si ce second signal n'arrive pas en 10 s
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.Pam
import Quickshell.Services.Polkit
import Quickshell.Services.Pipewire
import Quickshell.Services.Mpris
import Quickshell.Services.Notifications
import Quickshell.Services.SystemTray
import Quickshell.Services.UPower

ShellRoot {
  Component.onCompleted: console.log("QUICKSHELL_MINIMAL_TEST_READY modules=13 app=" + Qt.application.name)

  Timer {
    property int tries: 0
    interval: 250
    repeat: true
    running: true
    onTriggered: {
      tries++
      const screens = Quickshell.screens.map(s => s.name)
      const monitors = Hyprland.monitors.values.map(m => m.name)
      if (screens.length > 0 && monitors.length > 0 && Hyprland.focusedMonitor) {
        console.log("QUICKSHELL_MINIMAL_WAYLAND_READY wayland_screens=" + screens.join(",")
                    + " hyprland_monitors=" + monitors.join(",")
                    + " focused_monitor=" + Hyprland.focusedMonitor.name
                    + " focused_workspace=" + (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.name : "?")
                    + " tries=" + tries)
        running = false
      } else if (tries >= 40) {
        console.log("QUICKSHELL_MINIMAL_WAYLAND_TIMEOUT wayland_screens=" + screens.length
                    + " hyprland_monitors=" + monitors.length)
        running = false
      }
    }
  }
}
