/*
 * omarchy-mint — adaptation Linux Mint 22.3 (libwayland 1.22), compilation seule.
 *
 * Remplace /usr/include/wayland-client.h pendant la compilation de quickshell :
 * l'original inclut "wayland-client-protocol.h" entre guillemets, ce qui choisit
 * toujours la version 1.22 située dans le même dossier. Ici, le protocole vient
 * de la copie fournie par Qt 6.11.3 (voir wayland-client-protocol.h de ce dossier).
 * wayland-client-core.h reste celui du système : l'API cœur est identique.
 */
#ifndef OMARCHY_MINT_WAYLAND_CLIENT_H
#define OMARCHY_MINT_WAYLAND_CLIENT_H

#include <wayland-client-core.h>
#include "wayland-client-protocol.h"

#endif
