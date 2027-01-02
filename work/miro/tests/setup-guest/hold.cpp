#include <windows.h>
#include <msctf.h>
#include <cstdio>
#include <string>
int wmain(int argc, wchar_t** argv) {
    if(argc!=4 || FAILED(CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED))) return 1;
    const auto dll=LoadLibraryExW(argv[1],nullptr,LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR|LOAD_LIBRARY_SEARCH_SYSTEM32);
    if(!dll) return 2;
    auto factory=reinterpret_cast<decltype(&DllGetClassObject)>(GetProcAddress(dll,"DllGetClassObject"));
    CLSID id; IClassFactory* klass=nullptr; ITfTextInputProcessor* tip=nullptr;
    if(!factory || FAILED(CLSIDFromString(L"{3C5F0341-A49A-49E9-9BFD-91D58C89C2EC}",&id)) ||
       FAILED(factory(id,IID_PPV_ARGS(&klass))) || FAILED(klass->CreateInstance(nullptr,IID_PPV_ARGS(&tip)))) return 3;
    FILE* ready=nullptr; if(_wfopen_s(&ready,argv[2],L"w")||!ready) return 4;
    fprintf(ready,"%d-bit real TIP loaded\n",int(sizeof(void*)*8)); fclose(ready);
    DWORD start=GetTickCount();
    while(GetFileAttributesW(argv[3])==INVALID_FILE_ATTRIBUTES && GetTickCount()-start<900000) Sleep(50);
    if(GetFileAttributesW(argv[3])==INVALID_FILE_ATTRIBUTES) return 5;
    tip->Release(); klass->Release(); FreeLibrary(dll); CoUninitialize(); return 0;
}
