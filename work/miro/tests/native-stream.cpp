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
static int Replay(bool click) {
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
  bool handled=false;
  auto press=[&](unsigned key) {
    auto start=Clock::now();
    response.clear();
    handled=service.ProcessKeyEvent(weasel::KeyEvent(key,0),id,[&](std::wstring& line){
      response+=line;return true;
    });
    return std::chrono::duration_cast<std::chrono::microseconds>(Clock::now()-start).count();
  };
  std::string line;
  int index=0;
  auto cpu=[]() {
    FILETIME created,ended;
    ULARGE_INTEGER kernel{},user{};
    GetProcessTimes(GetCurrentProcess(),&created,&ended,
                    reinterpret_cast<FILETIME*>(&kernel),reinterpret_cast<FILETIME*>(&user));
    return (kernel.QuadPart+user.QuadPart)/10000;
  };
  const auto started=cpu();
  while(std::getline(std::cin,line)){
    service.FocusIn(0x4D13,id);
    service.SetOption(id,"ascii_mode",false);
    std::istringstream prompt(line);
    std::string raw;
    while(prompt>>raw){
      const auto split=raw.find(':');
      std::string goal;
      if(split!=std::string::npos){
        goal=raw.substr(split+1);
        raw.resize(split);
      }
      if(raw.find_first_not_of("abcdefghijklmnopqrstuvwxyz<.!")!=std::string::npos)return 12;
      const size_t erased=raw.find_first_not_of('!');
      if(erased>4)return 17;
      if(erased){
        for(size_t n=0;n<erased;++n){
          press(0xff08);
          if(handled)return 18;
        }
        // Host-side deletion checks are exercised separately by context-host.
        service.ConfirmErase(static_cast<DWORD>(erased),id);
      }
      std::string times;
      for(unsigned char letter:raw){
        if(letter=='!')continue;
        if(!times.empty())times+=",";
        // A period starts a new clause without changing fields. '<' is
        // a real Rime BackSpace inside the isolated composition.
        times+=std::to_string(press(letter=='<' ? 0xff08 : letter));
        if(letter=='.'){
          std::wstring punctuation;
          weasel::ResponseParser end(&punctuation);
          if(!end(response.data(),static_cast<UINT>(response.size()))||punctuation!=L"。")return 16;
        }
      }
      weasel::Context context;
      weasel::Config config;
      std::wstring commit;
      weasel::ResponseParser menu(&commit,&context,nullptr,&config);
      if(!menu(response.data(),static_cast<UINT>(response.size()))||context.cinfo.candies.empty())return 13;
      // Only consult the expected text after the production menu is ready.
      size_t selected=0;
      const auto& items=context.cinfo.candies;
      if(!goal.empty()){
        for(size_t i=0;i<items.size() && i<9;++i){
          if(wtou8(items[i].str)==goal){selected=i;break;}
        }
      }
      if(click)service.SelectCandidateOnCurrentPage(selected,id);
      auto confirm=press(click ? 0xff60 : selected ? '1'+selected : ' ');
      weasel::ResponseParser result(&commit);
      if(!result(response.data(),static_cast<UINT>(response.size())))return 14;
      if(commit.empty())service.ClearComposition(id);
      std::cout<<index<<'\t'<<raw<<'\t'<<wtou8(commit)<<'\t'<<times<<'\t'<<confirm<<'\t'<<selected;
      for(const auto& item:context.cinfo.candies)std::cout<<'\t'<<wtou8(item.str);
      std::cout<<'\n';
    }
    service.FocusOut(0,id);
    ++index;
  }
  PROCESS_MEMORY_COUNTERS memory{sizeof(memory)};
  if(!GetProcessMemoryInfo(GetCurrentProcess(),&memory,sizeof(memory)))return 15;
  std::cout<<"peak\t"<<memory.PeakWorkingSetSize<<'\t'<<cpu()-started<<'\n';
  service.RemoveSession(id);
  service.Finalize();
  return 0;
}
int main(int argc,char** argv) {
  CoInitialize(nullptr);
  _Module.Init(nullptr,GetModuleHandle(nullptr));
  const auto status=Replay(argc==2 && std::string(argv[1])=="--click");
  _Module.Term();
  CoUninitialize();
  return status;
}
