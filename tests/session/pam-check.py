#!/usr/bin/python3
# Authentification PAM réelle (libpam, pam_start_confdir) sur un dossier de configuration de
# TEST : aucune installation. Usage : pam-check.py DOSSIER SERVICE UTILISATEUR MOT_DE_PASSE
# Affiche le code de pam_authenticate (0 = succès, 7 = PAM_AUTH_ERR…).
import ctypes, ctypes.util, sys

confdir, service, user, password = sys.argv[1:5]
pam = ctypes.CDLL(ctypes.util.find_library("pam"))

class PamMessage(ctypes.Structure):
    _fields_ = [("msg_style", ctypes.c_int), ("msg", ctypes.c_char_p)]
class PamResponse(ctypes.Structure):
    _fields_ = [("resp", ctypes.c_char_p), ("resp_retcode", ctypes.c_int)]
CONV = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_int, ctypes.POINTER(ctypes.POINTER(PamMessage)),
                        ctypes.POINTER(ctypes.POINTER(PamResponse)), ctypes.c_void_p)
class PamConv(ctypes.Structure):
    _fields_ = [("conv", CONV), ("appdata_ptr", ctypes.c_void_p)]

libc = ctypes.CDLL(ctypes.util.find_library("c"))
libc.calloc.restype = ctypes.c_void_p
libc.strdup.restype = ctypes.c_void_p

@CONV
def conv(n, msgs, resp, _):
    arr = libc.calloc(n, ctypes.sizeof(PamResponse))
    r = ctypes.cast(arr, ctypes.POINTER(PamResponse))
    for i in range(n):
        if msgs[i].contents.msg_style in (1, 2):  # PROMPT_ECHO_OFF / ON
            r[i].resp = ctypes.cast(libc.strdup(password.encode()), ctypes.c_char_p)
    resp[0] = r
    return 0

handle = ctypes.c_void_p()
pam.pam_start_confdir.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.POINTER(PamConv), ctypes.c_char_p, ctypes.POINTER(ctypes.c_void_p)]
rc = pam.pam_start_confdir(service.encode(), user.encode(), ctypes.byref(PamConv(conv, None)), confdir.encode(), ctypes.byref(handle))
if rc != 0:
    print(f"start:{rc}"); sys.exit(0)
print(pam.pam_authenticate(handle, 0))
pam.pam_end(handle, 0)
