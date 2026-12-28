// Real server panel on an unselected desktop. No IPC, TIP registration or user input.
#include "stdafx.h"
#include <WeaselIPC.h>
#include <WeaselUI.h>
#include <RimeWithWeasel.h>
#include <WeaselUtility.h>
#include <ResponseParser.h>
#include <gdiplus.h>
#include <cstdio>
#include <string>
CAppModule _Module;

static int Replay() {
  wchar_t dir[MAX_PATH]{};
  auto length=GetEnvironmentVariableW(L"MIRO_STAGE_DATA",dir,MAX_PATH);
  fs::path data(dir);
  if(!length || length>=MAX_PATH || !data.is_absolute() || data.filename()!=L"data" ||
     data.parent_path().filename().wstring().rfind(L"Miro-Test-",0)!=0 ||
     WeaselUserDataPath()!=data) return 10;
  weasel::UI ui;
  RimeWithWeaselHandler service(&ui);
  HWND owner=CreateWindowExW(WS_EX_NOACTIVATE,L"STATIC",L"",WS_POPUP,0,0,1,1,nullptr,nullptr,GetModuleHandle(nullptr),nullptr);
  if(!owner || !ui.Create(owner) || !ui.hwnd())return 11;
  service.Initialize();
  wchar_t request[WEASEL_IPC_BUFFER_LENGTH]=L"session.client_app=miro-test.exe\nsession.client_type=tsf\n.\n";
  DWORD id=service.AddSession(request);
  if(!id)return 12;
  int failures=0;
  auto expect=[&](bool condition,const char* name){
    if(!condition){printf("FAIL %s\n",name);++failures;}
  };
  auto expire=[&](){
    // Let the real timer expire so a previous tip cannot mask the next one.
    ULONGLONG until=GetTickCount64()+3000;
    while(ui.IsCountingDown() && GetTickCount64()<until){
      MSG msg{};
      while(PeekMessage(&msg,nullptr,0,0,PM_REMOVE)){
        TranslateMessage(&msg);
        DispatchMessage(&msg);
      }
      if(ui.IsCountingDown())MsgWaitForMultipleObjects(0,nullptr,FALSE,20,QS_ALLINPUT);
    }
    expect(!ui.IsShown() && !ui.IsCountingDown(),"tip did not expire");
  };
  expire();
  auto check=[&](const char* name,bool expected=false){
    const bool visible=ui.IsShown(),timed=ui.IsCountingDown();
    printf("%s visible=%d timer=%d ascii=%d composing=%d\n",name,visible,timed,
           int(ui.status().ascii_mode),int(ui.status().composing));
    expect(visible==expected && timed==expected,name);
    expire();
  };
  std::wstring response;
  auto press=[&](int key,int mask=0){
    response.clear();
    service.ProcessKeyEvent(weasel::KeyEvent(key,mask),id,[&](std::wstring& line){
      response+=line;return true;
    });
    std::wstring commit;
    weasel::ResponseParser parser(&commit);
    parser(response.data(),static_cast<UINT>(response.size()));
    return commit;
  };
  auto type=[&](const std::string& word){for(char c:word)press(c);};
  auto shift=[&](int key){
    press(key,ibus::SHIFT_MASK);
    press(key,ibus::RELEASE_MASK);
  };
  service.FocusIn(0x4D13,id);
  check("focus");
  service.SetOption(id,"ascii_mode",false);
  check("same-mode");
  type("shi");
  check("typing");
  expect(press(' ')==L"是","space commit");
  check("space");
  type("ni");
  weasel::Context menu;
  weasel::Config config;
  weasel::ResponseParser parse(nullptr,&menu,nullptr,&config);
  bool parsed=parse(response.data(),static_cast<UINT>(response.size()));
  expect(parsed && menu.cinfo.candies.size()>=2,"number choices");
  auto actual=press('2');
  expect(menu.cinfo.candies.size()>=2 && actual==menu.cinfo.candies[1].str,"number commit");
  check("number");
  type("ni");
  press(ibus::BackSpace);
  check("delete-part");
  press(ibus::BackSpace);
  check("delete-all");
  press(ibus::BackSpace);
  check("backspace");
  press(ibus::Delete);
  check("delete");
  service.FocusOut(0,id);
  service.FocusIn(0x4D13,id);
  check("refocus");
  type("dashuju");
  expect(press(' ')==L"大数据","prediction commit");
  expect(ui.status().composing,"prediction pending");
  check("prediction");
  press(ibus::BackSpace);
  check("backspace-prediction");
  for(int i=0;i<12;++i){
    type("shi");
    expect(!press(i%2?'1':' ').empty(),"rapid commit");
    press(ibus::BackSpace);
    expect(!ui.IsCountingDown() && !ui.IsShown(),"rapid edit tip");
  }
  check("rapid-edit");
  shift(ibus::Shift_L);
  expect(ui.status().ascii_mode,"manual English");
  // TSF can report the field's capabilities just after the first key.
  service.FocusIn(0x4D13,id);
  check("shift-en",true);
  shift(ibus::Shift_L);
  expect(!ui.status().ascii_mode,"manual Chinese");
  check("shift-zh",true);
  service.SetOption(id,"ascii_mode",true);
  check("automatic-en");
  service.SetOption(id,"ascii_mode",false);
  check("automatic-zh");
  wchar_t other[WEASEL_IPC_BUFFER_LENGTH]=L"session.client_app=cmd.exe\nsession.client_type=tsf\n.\n";
  DWORD next=service.AddSession(other);
  if(!next)return 13;
  service.FocusIn(0x4D13,next);
  expect(ui.status().ascii_mode,"app rule");
  check("app-rule");
  service.FocusOut(0,next);
  service.RemoveSession(next);
  service.FocusIn(0x4D13,id);
  check("return-to-app");
  service.SetOption(id,"ascii_mode",true,true);
  expect(ui.status().ascii_mode,"language bar English");
  check("click-en",true);
  service.SetOption(id,"ascii_mode",true,true);
  check("repeat-click-same-mode");
  service.SetOption(id,"ascii_mode",false,true);
  expect(!ui.status().ascii_mode,"language bar Chinese");
  check("click-zh",true);
  press(ibus::Shift_L,ibus::SHIFT_MASK);
  press(ibus::Left,ibus::SHIFT_MASK);
  press(ibus::Shift_L,ibus::RELEASE_MASK);
  expect(!ui.status().ascii_mode,"Shift chord");
  check("shift-chord");
  shift(ibus::Shift_R);
  expect(ui.IsShown() && ui.IsCountingDown() && ui.status().ascii_mode,"rapid English");
  shift(ibus::Shift_R);
  expect(ui.IsShown() && ui.IsCountingDown() && !ui.status().ascii_mode,"rapid Chinese");
  type("shi");
  check("typing-after-switch");
  expect(press(' ')==L"是","commit after switch");
  check("commit-after-switch");
  shift(ibus::Shift_L);
  service.FocusOut(0,id);
  service.FocusIn(0x4D13,id);
  check("refocus-after-switch");
  service.SetOption(id,"ascii_mode",false);
  type("ni");
  shift(ibus::Shift_L);
  expect(ui.status().ascii_mode,"switch while composing");
  check("shift-composing",true);
  service.SetOption(id,"ascii_mode",false);
  check("automatic-return");
  shift(ibus::Shift_R);
  service.SetOption(id,"ascii_mode",false);
  check("sync-during-tip");
  press(ibus::Shift_L,ibus::SHIFT_MASK);
  Sleep(550);
  press(ibus::Shift_L,ibus::RELEASE_MASK);
  check("long-shift");
  service.SetOption(id,"full_shape",true);
  check("full-shape",true);
  service.RemoveSession(id);
  service.Finalize();
  ui.Destroy(true);
  DestroyWindow(owner);
  printf("notification failures=%d\n",failures);
  return failures?1:0;
}

int main(){
  setvbuf(stdout,nullptr,_IONBF,0);
  auto name=L"Miro-Test-Notifications-"+std::to_wstring(GetCurrentProcessId());
  HDESK desktop=CreateDesktopW(name.c_str(),nullptr,nullptr,0,GENERIC_ALL,nullptr);
  if(!desktop || !SetThreadDesktop(desktop))return 20;
  CoInitialize(nullptr);
  _Module.Init(nullptr,GetModuleHandle(nullptr));
  Gdiplus::GdiplusStartupInput input;
  ULONG_PTR token=0;
  if(Gdiplus::GdiplusStartup(&token,&input,nullptr)!=Gdiplus::Ok)return 21;
  int rc=Replay();
  Gdiplus::GdiplusShutdown(token);
  _Module.Term();
  CoUninitialize();
  return rc;
}
