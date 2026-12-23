// core/mute.c — mute=1 (cml_loader.cfg): the process' audio session is muted in Windows' mixer, for test runs on a PC somebody uses.
#define COBJMACROS
#define CINTERFACE
#include <windows.h>
#include <initguid.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <audiopolicy.h>
#include "config.h"
#include "loader_internal.h"

DEFINE_GUID(CLS_Enumerator, 0xBCDE0395, 0xE52F, 0x467C, 0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E);
DEFINE_GUID(IID_Enumerator, 0xA95664D2, 0x9614, 0x4F35, 0xA7, 0x46, 0xDE, 0x8D, 0xB6, 0x36, 0x17, 0xE6);
DEFINE_GUID(IID_SessionManager, 0xBFA971F1, 0x4D5E, 0x40BB, 0x93, 0x5E, 0x96, 0x70, 0x39, 0xBF, 0xBE, 0xE4);

void mute_bringup(void) {
    if (!config_get_bool("mute", 0)) return;
    HRESULT ci = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    IMMDeviceEnumerator *en = NULL; IMMDevice *dev = NULL; IAudioSessionManager *sm = NULL; ISimpleAudioVolume *v = NULL;
    HRESULT hr = CoCreateInstance(&CLS_Enumerator, NULL, CLSCTX_ALL, &IID_Enumerator, (void **)&en);
    if (SUCCEEDED(hr)) hr = IMMDeviceEnumerator_GetDefaultAudioEndpoint(en, eRender, eConsole, &dev);
    if (SUCCEEDED(hr)) hr = IMMDevice_Activate(dev, &IID_SessionManager, CLSCTX_ALL, NULL, (void **)&sm);
    if (SUCCEEDED(hr)) hr = IAudioSessionManager_GetSimpleAudioVolume(sm, NULL, FALSE, &v);
    if (SUCCEEDED(hr)) hr = ISimpleAudioVolume_SetMute(v, TRUE, NULL);
    ml_log("[mute] %s (0x%08lx)", SUCCEEDED(hr) ? "the process is muted" : "failed", (unsigned long)hr);
    if (FAILED(hr)) { ml_log("[mute] not running with sound on: exit"); ExitProcess(4); }   // asked to be silent: never play aloud
    if (v) ISimpleAudioVolume_Release(v);
    if (sm) IAudioSessionManager_Release(sm);
    if (dev) IMMDevice_Release(dev);
    if (en) IMMDeviceEnumerator_Release(en);
    if (SUCCEEDED(ci)) CoUninitialize();
}
