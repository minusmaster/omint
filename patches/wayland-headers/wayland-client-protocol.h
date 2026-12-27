/*
 * omarchy-mint — adaptation Linux Mint 22.3 (libwayland 1.22), compilation seule.
 *
 * Qt 6.11.3 embarque sa propre copie de wayland-client-protocol.h, générée avec
 * wayland >= 1.24 (interface wl_fixes), protégée par la même garde d'inclusion
 * (WAYLAND_CLIENT_PROTOCOL_H) que /usr/include/wayland-client-protocol.h de
 * libwayland 1.22. Selon l'ordre d'inclusion, l'une masque l'autre et les en-têtes
 * privés de QtWaylandClient ne trouvent plus wl_fixes.
 *
 * Ce fichier, placé en tête des chemins d'inclusion pendant la compilation de
 * quickshell uniquement (scripts/quickshell-configure.sh), fait utiliser partout
 * la copie de Qt, sur-ensemble de celle de libwayland 1.22.
 *
 * N'est jamais installé. Ne modifie ni /usr/include, ni le Qt isolé, ni les
 * sources de quickshell. Le chemin ci-dessous dépend de QT_VERSION :
 * scripts/quickshell-configure.sh vérifie qu'il correspond à versions.env.
 * Devient inutile quand le système fournira libwayland >= 1.24 (Mint 23).
 */
#include "/opt/omarchy/qt/6.11.3/include/QtWaylandClient/6.11.3/QtWaylandClient/private/wayland-wayland-client-protocol.h"
