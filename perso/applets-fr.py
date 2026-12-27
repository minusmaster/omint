#!/usr/bin/env python3
"""Applets de la barre en français, plus la limite de charge à 80 %.

Clone chaque applet intégrée avec omarchy-plugin-clone (copie dans
~/.config/omarchy/plugins/<utilisateur>.<nom>), puis y remplace les textes.
/opt/omarchy n'est jamais modifié. À lancer dans la session Omarchy.

  applets-fr.py            clone et traduit ; une applet déjà clonée est laissée
  applets-fr.py --essai D  traduit des copies dans le dossier D, sans rien activer

Retour à l'original : omarchy-plugin-remove <utilisateur>.<nom>
"""
import os, shutil, subprocess, sys, tempfile
from pathlib import Path

SHELL = Path(os.environ.get("OMARCHY_PATH", "/opt/omarchy/upstream/v4.0.4")) / "shell/plugins"
NB = "\u00a0"


def q(*pairs):
    """Remplacements de chaînes entières, guillemets compris."""
    return [(f'"{a}"', f'"{b}"') for a, b in pairs]


POWER_LIMIT = [
    ("  property string activeProfile: \"\"\n",
     "  property string activeProfile: \"\"\n"
     "  // Limite de charge d'UPower : vide = non prise en charge ou pas encore lue.\n"
     "  property var chargeLimits: []\n"
     "  readonly property bool chargeLimitSupported: chargeLimits.length > 0\n"
     "  readonly property bool chargeLimited: chargeLimitSupported && chargeLimits.indexOf(\"false\") === -1\n"),
    ("    profileIndex = Model.selectProfileIndex(profileIndex, delta, profiles)\n",
     "    // Le bouton de limite suit les profils dans l'ordre du curseur clavier.\n"
     "    profileIndex = Model.clampIndex(profileIndex + delta, profiles.length + (chargeLimitSupported ? 1 : 0))\n"),
    ("  function activateSelectedProfile() {\n",
     "  function activateSelectedProfile() {\n"
     "    if (chargeLimitSupported && profileIndex === profiles.length) {\n"
     "      toggleChargeLimit()\n"
     "      return\n"
     "    }\n"),
    ("    profileIndex = parsed.profileIndex\n",
     "    if (profileIndex !== profiles.length) profileIndex = parsed.profileIndex\n"),
    ("    if (!systemProc.running) systemProc.running = true\n",
     "    if (!systemProc.running) systemProc.running = true\n"
     "    if (!chargeLimitProc.running) chargeLimitProc.running = true\n"),
    ("  function togglePercentage() {\n    root.settings",
     "  function toggleChargeLimit() {\n"
     "    if (actionProc.running) return\n"
     "    actionProc.command = [\"bash\", \"-c\", \"for d in $(upower -e | grep /battery_BAT); do busctl call org.freedesktop.UPower \\\"$d\\\" org.freedesktop.UPower.Device EnableChargeThreshold b \\\"$1\\\"; done\", \"bash\", chargeLimited ? \"false\" : \"true\"]\n"
     "    actionProc.running = true\n"
     "  }\n\n"
     "  function togglePercentage() {\n    root.settings"),
    ("  Process {\n    id: actionProc\n",
     "  // Une ligne true/false par batterie qui accepte la limite.\n"
     "  Process {\n"
     "    id: chargeLimitProc\n"
     "    command: [\"bash\", \"-c\", \"for d in $(upower -e | grep /battery_BAT); do busctl get-property org.freedesktop.UPower \\\"$d\\\" org.freedesktop.UPower.Device ChargeThresholdSupported ChargeThresholdEnabled | paste -sd' '; done | sed -n 's/^b true b //p'\"]\n"
     "    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.chargeLimits = text.trim() === \"\" ? [] : text.trim().split(\"\\n\") }\n"
     "  }\n\n"
     "  Process {\n    id: actionProc\n"),
    ("        // ---------- Power profile picker ----------\n",
     "        Button {\n"
     "          visible: root.chargeLimitSupported\n"
     "          width: parent.width\n"
     "          iconText: root.chargeLimited ? \"󰄬\" : \"󰂁\"\n"
     "          iconSize: Style.font.title\n"
     f"          text: root.chargeLimited ? \"Charge limitée à 80{NB}%\" : \"Limiter la charge à 80{NB}%\"\n"
     "          fontSize: Style.font.bodySmall\n"
     "          foreground: root.bar.foreground\n"
     "          fontFamily: root.bar.fontFamily\n"
     "          horizontalPadding: Style.spacing.controlPaddingX\n"
     "          verticalPadding: Style.spacing.controlPaddingY + Style.space(2)\n"
     "          bordered: true\n"
     "          active: root.chargeLimited\n"
     "          hasCursor: root.cursorActive && root.profileIndex === root.profiles.length\n"
     "          onClicked: root.toggleChargeLimit()\n"
     "          onHovered: function(h) {\n"
     "            if (h) {\n"
     "              root.cursorActive = true\n"
     "              root.profileIndex = root.profiles.length\n"
     "            }\n"
     "          }\n"
     "        }\n\n"
     "        // ---------- Power profile picker ----------\n"),
]

T = {
    "power": {
        "Panel.qml": POWER_LIMIT + q(
            ("Pumping power", "Pompe le courant"), ("Injecting electrons", "Injecte des électrons"),
            ("Pouring juice", "Verse du jus"), ("Amassing watts", "Amasse des watts"),
            ("Hoarding joules", "Entasse des joules"), ("Sucking volts", "Aspire des volts"),
            ("Topping reserves", "Remplit les réserves"), ("Soaking amps", "Absorbe des ampères"),
            ("Inhaling kilowatts", "Inhale des kilowatts"), ("Slurping power", "Sirote le courant"),
            ("Spending joules", "Dépense des joules"), ("Draining watts", "Vide les watts"),
            ("Burning electrons", "Brûle des électrons"), ("Sipping juice", "Boit du jus"),
            ("Spending coulombs", "Dépense des coulombs"), ("Bleeding amps", "Perd des ampères"),
            ("Guzzling volts", "Engloutit des volts"), ("Munching reserves", "Grignote les réserves"),
            ("Fully charged", "Chargée"), ("Battery", "Batterie"), ("Battery size", "Capacité"),
            ("Charge cycles", "Cycles"), ("Charge limit", "Limite"), ("Time left", "Restant"),
            ("Time to full", "Pleine dans"), ("Battery state", "État"), ("Discharging", "Décharge"),
            ("Charging", "Charge"), ("Holding", "Maintenue"), ("POWER PROFILE", "PROFIL D'ÉNERGIE"),
        ) + [("text: String(modelData).charAt(0).toUpperCase() + String(modelData).slice(1)",
              'text: ({ "power-saver": "Économie", "balanced": "Équilibré", "performance": "Performance" })[modelData] || String(modelData)')],
        "Model.js": q(("Threshold", "Limite atteinte"), ("On battery", "Sur batterie"),
                      ("Fully charged", "Chargée"), ("Charging", "En charge")),
    },
    "audio": {
        "Panel.qml": q(("Mute", "Couper le son"), ("Unmute", "Rétablir le son"), ("Audio", "Son"),
                       ("OUTPUT", "SORTIE"), ("INPUT", "ENTRÉE")),
        "Model.js": q(("Muted", "Muet"), ("Silenced", "Silence"), ("Concert hall", "Salle de concert"),
                      ("Party mode", "Mode fête"), ("Cranked up", "À fond"), ("Steady groove", "Bon rythme"),
                      ("Easy listening", "Écoute tranquille"), ("Murmur", "Murmure"),
                      ("Whisper", "Chuchotement"), ("Unknown", "Inconnu"), ("Stream", "Flux")),
    },
    "bluetooth": {
        "Panel.qml": q(
            ("Untangling wires", "Démêle les fils"), ("Streaming vikings", "Diffuse des vikings"),
            ("Pairing mysteries", "Associe des mystères"), ("Herding headsets", "Rassemble les casques"),
            ("Taming radios", "Dompte les radios"), ("Summoning speakers", "Invoque les enceintes"),
            ("Wrangling codecs", "Dresse les codecs"), ("Polishing packets", "Lustre les paquets"),
            ("No adapter", "Aucun adaptateur"), ("Turned Off", "Désactivé"),
            ("Turn Bluetooth off", "Désactiver le Bluetooth"), ("Turn Bluetooth on", "Activer le Bluetooth"),
            ("PAIRED", "ASSOCIÉS"), ("AVAILABLE", "DISPONIBLES"), ("CONNECTED", "CONNECTÉS"),
            ("No Bluetooth adapter", "Aucun adaptateur Bluetooth"),
            ("Turn Bluetooth on to scan", "Activez le Bluetooth pour chercher"),
            ("Scanning for devices…", "Recherche d'appareils…"),
            ("Disconnect", "Déconnecter"), ("Pair", "Associer"), ("Connect", "Connecter"),
            ("Forgetting…", "Oubli…"), ("Disconnecting…", "Déconnexion…"), ("Connected", "Connecté"),
            ("Connecting…", "Connexion…"), ("Device", "Appareil"), ("Forget", "Oublier")),
    },
    "monitor": {
        "Panel.qml": q(("Display", "Écran"), ("FIXED BRIGHTNESS", "LUMINOSITÉ FIXE"),
                       ("BRIGHTNESS", "LUMINOSITÉ"), ("TEXT SIZE", "TAILLE DU TEXTE"),
                       ("SCALE", "ÉCHELLE"), ("DISPLAYS", "ÉCRANS"), (" · focused", " · actif")),
        "Model.js": q(("Sun blast", "Plein soleil"), ("Solar flare", "Éruption solaire"),
                      ("Golden hour", "Heure dorée"), ("Even day", "Jour égal"),
                      ("Soft glow", "Lueur douce"), ("Lamp light", "Lumière de lampe"),
                      ("Candlelit", "À la bougie"), ("Night owl", "Oiseau de nuit")),
    },
    "clock": {
        # Qt.formatDate(date, "format") rend toujours de l'anglais : il faut passer la locale.
        "BarWidget.qml": [
            ("    return Qt.formatDateTime(date, activeFormat.replace(/ww/g, Model.isoWeekLiteral(date.getFullYear(), date.getMonth(), date.getDate())))",
             "    var texte = date.toLocaleString(Qt.locale(\"fr_FR\"), activeFormat.replace(/ww/g, Model.isoWeekLiteral(date.getFullYear(), date.getMonth(), date.getDate())))\n"
             "    return texte.charAt(0).toUpperCase() + texte.slice(1)"),
            ("'W'ww", "'S'ww")],
        "Model.js": [("'W'ww", "'S'ww")],
        "Panel.qml": [
            ('Qt.locale("en_US")', 'Qt.locale("fr_FR")'),
            ("labelLocale.dayName(weekday, Locale.ShortFormat)).toUpperCase()",
             'labelLocale.dayName(weekday, Locale.ShortFormat)).replace(".", "").toUpperCase()'),
            ('Qt.formatDate(root.today, "MMMM d")', 'root.today.toLocaleDateString(root.labelLocale, "d MMMM")'),
            ('Qt.formatDate(root.viewDate, "MMMM yyyy")', 'root.viewDate.toLocaleDateString(root.labelLocale, "MMMM yyyy")'),
            ("  // The interface is English throughout, so day names are not taken from the\n"
             "  // system locale. Where the week starts still is: that is a regional\n"
             "  // convention rather than a translation, and it stays overridable above.\n", ""),
            ("  // English short day names, matching the rest of the interface.\n", ""),
            ('text: "W"', 'text: "S"'),
        ] + q(("Back to today", "Revenir à aujourd'hui"), ("BORN", "NÉ EN"), ("LIVE TO", "JUSQU'À"),
              ("year", "année"), ("LIFE", "VIE"),
              ("Start weeks on ", "Commencer la semaine le "),
              ("Previous month", "Mois précédent"), ("Next month", "Mois suivant")),
    },
    "weather": {
        "Panel.qml": [('Qt.formatDate(date, "dddd")', 'date.toLocaleDateString(Qt.locale("fr_FR"), "dddd")'),
                      ("&language=en&", "&language=fr&"),
                      # Les libellés français sont plus longs.
                      ("fittedContentWidth(Style.space(480))", "fittedContentWidth(Style.space(520))")]
        + q(("Search city", "Chercher une ville"), ("FEELS", "RESSENTI"), ("WIND", "VENT"),
            ("HUMID", "HUMIDITÉ"), ("Fetching forecast…", "Chargement des prévisions…")),
    },
    "network": {
        "Panel.qml": [("    text: provider\n", '    text: provider === "Custom" ? "Autre" : provider\n')] + q(
            ("Wiring bits", "Câble des bits"), ("Handling packets", "Manipule des paquets"),
            ("Sorting frames", "Trie des trames"), ("Hauling bytes", "Transporte des octets"),
            ("Routing crumbs", "Route des miettes"), ("Counting collisions", "Compte les collisions"),
            ("Bending light", "Courbe la lumière"),
            ("Turn Wi-Fi off", "Désactiver le Wi-Fi"), ("Turn Wi-Fi on", "Activer le Wi-Fi"),
            ("Timed out connecting", "Délai de connexion dépassé"),
            ("Timed out disconnecting", "Délai de déconnexion dépassé"),
            ("Timed out forgetting", "Délai d'oubli dépassé"),
            ("Show QR code", "Afficher le QR code"), ("Run a speed test", "Tester le débit"),
            ("Disconnected", "Déconnecté"), ("No connection", "Aucune connexion"),
            ("NOT CONNECTED", "NON CONNECTÉ"), ("Packet Loss", "Pertes"), ("Receiving", "Réception"),
            ("Sending", "Envoi"), ("Downloaded", "Reçu"), ("Uploaded", "Envoyé"),
            ("IP Address", "Adresse IP"), ("Copy IP", "Copier l'IP"), ("Gateway", "Passerelle"),
            ("Copy gateway", "Copier la passerelle"), ("AUTOMATIC", "AUTOMATIQUE"),
            ("Let Wi-Fi pick the band", "Laisser le Wi-Fi choisir la bande"), ("Stay on ", "Rester en "),
            ("DNS PROVIDER", "FOURNISSEUR DNS"), ("Use DNS from DHCP", "Utiliser le DNS du DHCP"),
            ("Set DNS to Cloudflare", "Utiliser le DNS de Cloudflare"),
            ("Set DNS to Google", "Utiliser le DNS de Google"),
            ("Set custom DNS servers", "Choisir d'autres serveurs DNS"),
            ("SCANNING WI-FI…", "RECHERCHE WI-FI…"), ("Connecting…", "Connexion…"),
            ("Disconnecting…", "Déconnexion…"), ("Forgetting…", "Oubli…"), ("Failed", "Échec"),
            ("Connected", "Connecté"), ("Forget network", "Oublier le réseau"), ("Hidden", "Masqué"),
            ("Identity (user@domain)", "Identifiant (utilisateur@domaine)"),
            ("Passphrase", "Mot de passe"), ("Wrong password", "Mot de passe incorrect"),
            ("Connecting...", "Connexion…"), ("Connect", "Se connecter"),
            ("Copy to clipboard", "Copier")),
        "Model.js": [('band + "ghz"', 'String(band).replace(".", ",") + " GHz"'),
                     ('"WI-FI BAND: " + label.toUpperCase()', f'"BANDE WI-FI{NB}: " + label'),
                     ('" KB"', '" Ko"'), ('" MB"', '" Mo"'), ('" GB"', '" Go"'), ('" B"', '" o"')] + q(
            ("WI-FI BAND", "BANDE WI-FI"), ("Let Wi-Fi pick the band", "Laisser le Wi-Fi choisir la bande"),
            ("Stay on ", "Rester en "), ("Timeout", "Délai dépassé"),
            ("KNOWN NETWORKS", "RÉSEAUX CONNUS"), ("OTHER NETWORKS", "AUTRES RÉSEAUX"),
            ("Passphrase required", "Mot de passe requis"), ("Wrong password", "Mot de passe incorrect"),
            ("Network lost", "Réseau perdu"), ("Disconnected", "Déconnecté"),
            ("Connection failed", "Échec de la connexion"), ("Failed to connect", "Connexion impossible")),
    },
    "wifiqr": {
        "Panel.qml": q(("Could not generate the Wi-Fi QR code", "Impossible de créer le QR code Wi-Fi"),
                       ("Could not read the Wi-Fi password", "Impossible de lire le mot de passe Wi-Fi"),
                       ("Generating QR code…", "Création du QR code…"),
                       ("Scan to join this network", "Scannez pour rejoindre ce réseau"),
                       ("Show password", "Afficher le mot de passe")),
    },
    "speedtest": {
        "Panel.qml": q(("Speed test failed", "Échec du test de débit"), ("DOWNLOAD", "RÉCEPTION"),
                       ("UPLOAD", "ENVOI"), ("Measure again via fast.com", "Refaire la mesure avec fast.com")),
    },
    "agents": {
        "Panel.qml": [
            ('dayName(day.date) + " " + (parsed.getMonth() + 1) + "/" + parsed.getDate()',
             'dayName(day.date) + " " + parsed.getDate() + "/" + (parsed.getMonth() + 1)'),
            ('["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]', '["Dim", "Lun", "Mar", "Mer", "Jeu", "Ven", "Sam"]'),
            ('days + "d " + (hours % 24) + "h"', 'days + " j " + (hours % 24) + " h"'),
            ('hours + "h " + (minutes % 60) + "m"', 'hours + " h " + (minutes % 60) + " min"'),
            ('Math.max(1, minutes) + "m"', 'Math.max(1, minutes) + " min"'),
            ('" device" + (provider.syncDeviceCount === 1 ? "" : "s")', '" appareil" + (provider.syncDeviceCount === 1 ? "" : "s")'),
        ] + q(("Monthly", "Mois"), ("Weekly", "Semaine"), ("Limit", "Limite"), ("now", "maintenant"),
              (" spent of ", " dépensés sur "), (" funded", " versés"), (" · estimated", " · estimation"),
              ("Subscription", "Abonnement"), ("Today", "Auj."), (" tokens", " jetons"),
              (" prompts · ", " requêtes · "), ("In ", "Entrée "), (" · out ", " · sortie "),
              (" · cache read ", " · cache lu "), (" · cache write ", " · cache écrit "),
              ("Merged from ", "Total de "),
              ("No AI coding subscriptions found.\\nAgents show up here once you've used them.",
               "Aucun abonnement d'IA trouvé.\\nLes agents apparaissent ici après leur première utilisation."),
              ("BALANCE", "SOLDE"), ("Prepaid credits", "Crédits prépayés"), ("LIMITS", "LIMITES"),
              ("TOKENS BY DAY", "JETONS PAR JOUR"), ("TOKENS BY MODEL", "JETONS PAR MODÈLE"),
              ("Resets in ", "Remise à zéro dans ")),
        "Main.qml": [('toFixed(1) + "B"', 'toFixed(1) + " Md"'), ('toFixed(1) + "M"', 'toFixed(1) + " M"'),
                     ('toFixed(1) + "K"', 'toFixed(1) + " k"')] + q(("Unknown", "Inconnu")),
    },
    "indicators": {
        # Dans la copie, les indicateurs sont à côté du widget.
        "Indicators.qml": [("../indicators", "indicators")],
        "indicators/Dictation.qml": q(("Dictate", "Dicter")),
        "indicators/Dnd.qml": q(("Allow Notifications", "Autoriser les notifications"),
                                ("Silence Notifications", "Couper les notifications")),
        "indicators/NightLight.qml": q(("Day Light", "Lumière du jour"), ("Night Light", "Lumière nocturne")),
        "indicators/ScreenRecording.qml": q(("Stop recording", "Arrêter l'enregistrement"),
                                            ("Screen Recording", "Enregistrer l'écran")),
        "indicators/StayAwake.qml": q(("Allow Idle Lock & Screensaver", "Autoriser le verrouillage et l'économiseur"),
                                      ("Stay Awake", "Rester éveillé")),
    },
    "system-update": {
        "SystemUpdate.qml": q(("Pending Omarchy Updates", "Mises à jour en attente")),
    },
    "tray": {
        "Tray.qml": q(("Tray icons", "Icônes de la zone de notification"),
                      ("Pinned icons stay visible. Hidden icons never show.",
                       "Les icônes épinglées restent visibles. Les icônes masquées n'apparaissent jamais."),
                      ("No tray items reporting.", "Aucune icône pour l'instant."), ("Unknown", "Inconnu"),
                      ("Unpin", "Détacher"), ("Pin", "Épingler"), ("Show", "Afficher"), ("Hide", "Masquer")),
    },
}


def translate(folder, name):
    """Prépare tous les fichiers avant d'écrire : un texte introuvable n'en modifie aucun."""
    out = {}
    for file, pairs in T[name].items():
        text = (folder / file).read_text()
        for old, new in pairs:
            if old not in text:
                raise SystemExit(f"{name}/{file} : texte introuvable, Omarchy a changé ? {old[:70]!r}")
            text = text.replace(old, new)
        out[folder / file] = text
    for path, text in out.items():
        path.write_text(text)


def stage(name, dest):
    """Même copie que omarchy-plugin-clone, pour l'essai et le contrôle avant clonage."""
    for base in (SHELL / "panels" / name, SHELL / name):
        if base.is_dir():
            return shutil.copytree(base, dest / name)
    folder = dest / name
    folder.mkdir()
    for file in T[name]:
        source = SHELL / "bar" / (file if "/" in file else f"widgets/{file}")
        (folder / file).parent.mkdir(exist_ok=True)
        shutil.copy(source, folder / file)
    return folder


def main():
    if sys.argv[1:2] == ["--essai"]:
        dest = Path(sys.argv[2])
        dest.mkdir(parents=True)
        for name in T:
            translate(stage(name, dest), name)
        return print(f"{len(T)} applets traduites dans {dest}")

    with tempfile.TemporaryDirectory() as tmp:
        # Contrôle complet d'abord : rien n'est activé si un texte manque.
        check = Path(tmp) / "essai"
        check.mkdir()
        for name in T:
            translate(stage(name, check), name)
        # Sans ça, chaque clonage affiche une notification.
        quiet = Path(tmp) / "bin"
        quiet.mkdir()
        (quiet / "omarchy-notification-send").symlink_to("/bin/true")
        env = {**os.environ, "PATH": f"{quiet}:{os.environ['PATH']}"}
        for name in T:
            folder = Path.home() / ".config/omarchy/plugins" / f"{os.environ['USER']}.{name}"
            if folder.exists():
                print(f"{name} : déjà cloné, laissé tel quel")
                continue
            subprocess.run(["omarchy-plugin-clone", f"omarchy.{name}"], env=env, check=True)
            # Fichiers déjà traduits et contrôlés : omarchy-plugin-clone modifie parfois sa copie.
            for file in T[name]:
                shutil.copy(check / name / file, folder / file)
    # L'ancre du centre est comparée au nom exact : sans ça l'horloge n'est plus centrée.
    config = Path.home() / ".config/omarchy/shell.json"
    text = config.read_text()
    text = text.replace('"centerAnchor": "omarchy.clock"', f'"centerAnchor": "{os.environ["USER"]}.clock"')
    config.write_text(text.replace("'W'ww", "'S'ww"))
    print("Relancer la barre : omarchy-restart-shell")


if __name__ == "__main__":
    main()
