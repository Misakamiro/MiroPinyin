// Run the production key/response/commit path without starting IPC or a TIP.
// Input is a sequence of synthetic pinyin segments, one sentence per line.
#include "stdafx.h"
#include <WeaselIPC.h>
#include <WeaselUI.h>
#include <RimeWithWeasel.h>
#include <WeaselUtility.h>
#include <ResponseParser.h>
#include <chrono>
#include <iostream>
#include <psapi.h>
#include <sstream>
CAppModule _Module;
static int Replay() {
  WCHAR dir[MAX_PATH]{};
  auto n=GetEnvironmentVariableW(L"MIRO_STAGE_DATA",dir,MAX_PATH);
  fs::path data(dir);
  if(!n||n>=MAX_PATH||!data.is_absolute()||data.filename()!=L"data"||
      data.parent_path().filename().wstring().rfind(L"Miro-Test-",0)!=0||
      WeaselUserDataPath()!=data)return 10;
  weasel::UI ui;
  RimeWithWeaselHandler service(&ui);
  service.Initialize();
  wchar_t request[WEASEL_IPC_BUFFER_LENGTH]=L"session.client_app=miro-test.exe\nsession.client_type=tsf\n.\n";
  DWORD id=service.AddSession(request);
  if(!id)return 11;
  std::cout << "loaded\t" << !!GetModuleHandleW(L"miro_lm.dll")
            << '\t' << !!GetModuleHandleW(L"onnxruntime.dll") << '\n';
  using Clock=std::chrono::steady_clock;
  std::wstring response;
  auto press=[&](unsigned key) {
    auto start=Clock::now();
    response.clear();
    service.ProcessKeyEvent(weasel::KeyEvent(key,0),id,[&](std::wstring& line){
      response+=line;return true;
    });
    return std::chrono::duration_cast<std::chrono::microseconds>(Clock::now()-start).count();
  };
  std::string line;
  int index=0;
  while(std::getline(std::cin,line)){
    service.FocusIn(0x4D13,id);
    service.SetOption(id,"ascii_mode",false);
    std::istringstream prompt(line);
    std::string raw;
    while(prompt>>raw){
      if(raw.find_first_not_of("abcdefghijklmnopqrstuvwxyz")!=std::string::npos)return 12;
      std::string times;
      for(unsigned char letter:raw){
        if(!times.empty())times+=",";
        times+=std::to_string(press(letter));
      }
      weasel::Context context;
      weasel::Config config;
      std::wstring commit;
      weasel::ResponseParser menu(&commit,&context,nullptr,&config);
      if(!menu(response.data(),static_cast<UINT>(response.size()))||context.cinfo.candies.empty())return 13;
      auto confirm=press(' ');
      weasel::ResponseParser result(&commit);
      if(!result(response.data(),static_cast<UINT>(response.size())))return 14;
      if(commit.empty())service.ClearComposition(id);
      std::cout<<index<<'\t'<<raw<<'\t'<<wtou8(commit)<<'\t'<<times<<'\t'<<confirm;
      for(const auto& item:context.cinfo.candies)std::cout<<'\t'<<wtou8(item.str);
      std::cout<<'\n';
    }
    service.FocusOut(0,id);
    ++index;
  }
  PROCESS_MEMORY_COUNTERS memory{sizeof(memory)};
  if(!GetProcessMemoryInfo(GetCurrentProcess(),&memory,sizeof(memory)))return 15;
  std::cout<<"peak\t"<<memory.PeakWorkingSetSize<<'\n';
  service.RemoveSession(id);
  service.Finalize();
  return 0;
}
int main() {
  CoInitialize(nullptr);
  _Module.Init(nullptr,GetModuleHandle(nullptr));
  const auto status=Replay();
  _Module.Term();
  CoUninitialize();
  return status;
}
