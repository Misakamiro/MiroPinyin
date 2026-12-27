// Load a test-bundle TIP directly. No COM registration, focus changes or input injection.
#include <windows.h>
#include <msctf.h>
#include <cstdio>
#include <string>
#include <MiroGame.h>

static bool GameAnchors() {
  for (RECT area : {RECT{0,0,1920,1080}, RECT{-2560,-250,0,1190}, RECT{1920,0,5760,2160}}) {
    RECT caret{area.left+27,area.top+40,area.left+28,area.top+64};
    auto actual=MiroGameAnchor(area,caret,true);
    if (!EqualRect(&actual,&caret)) return false;
    auto fallback=MiroGameAnchor(area,caret,false);
    if (fallback.left!=area.left+(area.right-area.left)/32 ||
        fallback.top!=area.bottom-(area.bottom-area.top)/6) return false;
    for (auto bad : {RECT{}, RECT{area.right,0,area.right+1,10}, area}) {
      actual=MiroGameAnchor(area,bad,true);
      if (!EqualRect(&actual,&fallback)) return false;
    }
  }
  return true;
}

// Reject the first event subscription before any real keyboard or IPC setup.
struct RefusingHost final : ITfThreadMgr {
  ULONG refs=1;
  STDMETHODIMP QueryInterface(REFIID iid,void** out) override {
    *out=nullptr;
    if (iid!=IID_IUnknown && iid!=IID_ITfThreadMgr) return E_NOINTERFACE;
    *out=static_cast<ITfThreadMgr*>(this); AddRef(); return S_OK;
  }
  STDMETHODIMP_(ULONG) AddRef() override {return ++refs;}
  STDMETHODIMP_(ULONG) Release() override {return --refs;}
  STDMETHODIMP Activate(TfClientId*) override {return E_NOTIMPL;}
  STDMETHODIMP Deactivate() override {return E_NOTIMPL;}
  STDMETHODIMP CreateDocumentMgr(ITfDocumentMgr**) override {return E_NOTIMPL;}
  STDMETHODIMP EnumDocumentMgrs(IEnumTfDocumentMgrs**) override {return E_NOTIMPL;}
  STDMETHODIMP GetFocus(ITfDocumentMgr**) override {return E_NOTIMPL;}
  STDMETHODIMP SetFocus(ITfDocumentMgr*) override {return E_NOTIMPL;}
  STDMETHODIMP AssociateFocus(HWND,ITfDocumentMgr*,ITfDocumentMgr**) override {return E_NOTIMPL;}
  STDMETHODIMP IsThreadFocus(BOOL*) override {return E_NOTIMPL;}
  STDMETHODIMP GetFunctionProvider(REFCLSID,ITfFunctionProvider**) override {return E_NOTIMPL;}
  STDMETHODIMP EnumFunctionProviders(IEnumTfFunctionProviders**) override {return E_NOTIMPL;}
  STDMETHODIMP GetGlobalCompartment(ITfCompartmentMgr**) override {return E_NOTIMPL;}
};

static int CheckInstance(IClassFactory* klass,const std::wstring& marker,bool reject) {
  ITfTextInputProcessor* tip = nullptr;
  if (FAILED(klass->CreateInstance(nullptr, IID_PPV_ARGS(&tip)))) return 5;
  auto event = OpenEventW(SYNCHRONIZE, FALSE, marker.c_str());
  if (!event) return 7;
  CloseHandle(event);
  ITfKeyEventSink* keyboard = nullptr;
  ITfMouseSink* mouse = nullptr;
  if (FAILED(tip->QueryInterface(IID_PPV_ARGS(&keyboard))) ||
      FAILED(tip->QueryInterface(IID_PPV_ARGS(&mouse)))) return 6;
  mouse->Release();
  keyboard->Release();
  if (reject) {
    RefusingHost host;
    if (SUCCEEDED(tip->Activate(&host,1)) || host.refs!=1) return 9;
    if (FAILED(tip->Deactivate())) return 10;
  }
  if (tip->Release()!=0) return 11;
  if (OpenEventW(SYNCHRONIZE,FALSE,marker.c_str())) return 12;
  return 0;
}

int wmain(int argc, wchar_t** argv) {
  if (argc != 2 || FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) return 1;
  if (!GameAnchors()) return 8;
  std::puts("PASS game positioning arithmetic: 1080p, 1440p left monitor and 4K right monitor");
  std::wstring root = argv[1];
  root.erase(root.find_last_of(L"/\\"));
  root.erase(root.find_last_of(L"/\\"));
  std::wstring marker = L"Local\\MiroPinyin.Client." + root.substr(root.find_last_of(L"/\\") + 1);
  CLSID id;
  if (FAILED(CLSIDFromString(L"{3C5F0341-A49A-49E9-9BFD-91D58C89C2EC}", &id))) return 3;
  DWORD before=0,after=0;
  for(int cycle=0;cycle<9;++cycle){
    auto dll=LoadLibraryExW(argv[1],nullptr,LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR|LOAD_LIBRARY_SEARCH_SYSTEM32);
    if(!dll)return 2;
    auto factory=reinterpret_cast<decltype(&DllGetClassObject)>(GetProcAddress(dll,"DllGetClassObject"));
    auto unload=reinterpret_cast<decltype(&DllCanUnloadNow)>(GetProcAddress(dll,"DllCanUnloadNow"));
    IClassFactory* klass=nullptr;
    if(!factory||!unload||FAILED(factory(id,IID_PPV_ARGS(&klass))))return 4;
    for(int i=0;i<8;++i){
      int result=CheckInstance(klass,marker,i%2!=0);
      if(result)return result;
    }
    klass->Release();
    if(unload()!=S_OK||!FreeLibrary(dll)||GetModuleHandleW(argv[1]))return 13;
    if(!cycle&&!GetProcessHandleCount(GetCurrentProcess(),&before))return 14;
  }
  if(!GetProcessHandleCount(GetCurrentProcess(),&after)||after>before+2)return 15;
  std::printf("PASS 64 releases including 32 activation failures, 8 reloads, handle delta %ld\n",long(after)-long(before));
  CoUninitialize();
  std::printf("PASS %d-bit TSF factory, keyboard and mouse interfaces\n", int(sizeof(void*) * 8));
  return 0;
}
