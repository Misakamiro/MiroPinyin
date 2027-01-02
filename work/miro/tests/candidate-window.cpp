// Isolated native candidate-window fixture. Never open or modify the installed IME.
#include <windows.h>
#include <atlbase.h>
#include <atlwin.h>
#include <wtl/atlapp.h>
#include <dwmapi.h>
#include <gdiplus.h>
#include <filesystem>
#include <fstream>
#include <cstdio>
#include <WeaselUI.h>
CAppModule _Module;
using namespace weasel;
namespace fs=std::filesystem;
static bool isolated=false;

static void pump() {
  MSG msg;
  for (int i=0;i<10;++i) {
    while(PeekMessage(&msg,nullptr,0,0,PM_REMOVE)) {
      TranslateMessage(&msg);
      DispatchMessage(&msg);
    }
    Sleep(8);
  }
  DwmFlush();
}

static void capture(HWND panel,HWND backing,const fs::path& path,int dpi) {
  pump();
  if(isolated){
    if(!IsWindowVisible(panel)||GetForegroundWindow()==panel)exit(26);
    return;
  }
  RECT r{},back{};
  GetWindowRect(panel,&r);
  GetWindowRect(backing,&back);
  int width=r.right-r.left,height=r.bottom-r.top;
  printf("panel %d x %d at %ld,%ld dpi %u\n", width,height,r.left,r.top,GetDpiForWindow(panel)); fflush(stdout);
  if (width<100||height<20||r.left<back.left||r.top<back.top||r.right>back.right||r.bottom>back.bottom) exit(5);
  // Do not capture anything belonging to another application.
  HWND w=GetTopWindow(nullptr);
  bool seen=false;
  for (;w && w!=backing;w=GetWindow(w,GW_HWNDNEXT)) {
    if(w==panel)seen=true;
    RECT bounds{},common{}; DWORD cloaked=0;
    if (w==panel||!IsWindowVisible(w)||!GetWindowRect(w,&bounds)||!IntersectRect(&common,&bounds,&r)) continue;
    DwmGetWindowAttribute(w,DWMWA_CLOAKED,&cloaked,sizeof(cloaked));
    if (!cloaked) exit(6);
  }
  if (!w || !seen) exit(6);
  HDC dc=GetDC(nullptr), copy=CreateCompatibleDC(dc);
  HBITMAP bitmap=CreateCompatibleBitmap(dc,width,height);
  auto saved=SelectObject(copy,bitmap);
  if(!BitBlt(copy,0,0,width,height,dc,r.left,r.top,SRCCOPY|CAPTUREBLT)) exit(7);
  // The white backing must remain visible through all four shadow corners.
  if(path.filename()==L"ni.png"){
    for(int x:{1,width-2})for(int y:{1,height-2})
      if(GetGValue(GetPixel(copy,x,y))<180)exit(33);
  }
  // The main candidate row and the fallback row must both have visible ink.
  if(path.filename()==L"fallback.png" || path.filename()==L"inline.png"){
    int ink=0;
    for(int y=MulDiv(20,dpi,96);y<MulDiv(48,dpi,96);++y)
      for(int x=MulDiv(26,dpi,96);x<MulDiv(76,dpi,96);++x)
        if(GetGValue(GetPixel(copy,x,y))<175)++ink;
    if(ink<30)exit(25);
  }
  SelectObject(copy,saved);
  {
    Gdiplus::Bitmap image(bitmap,nullptr);
    CLSID png={0x557cf406,0x1a04,0x11d3,{0x9a,0x73,0,0,0xf8,0x1e,0xf3,0x2e}};
    if(image.Save(path.c_str(),&png,nullptr)!=Gdiplus::Ok) exit(8);
  }
  DeleteObject(bitmap);DeleteDC(copy);ReleaseDC(nullptr,dc);
}

int wmain(int argc,wchar_t** argv){
  if(argc<2)return 1;
  auto dir=fs::absolute(argv[1]);
  if (fs::exists(dir) || !fs::create_directories(dir/L"MiroPinyin/data") ||
      !SetEnvironmentVariableW(L"APPDATA",dir.c_str())) return 9;
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  isolated=argc>3 && !wcscmp(argv[3],L"isolated");
  const bool failPresent=argc>3 && !wcscmp(argv[argc-1],L"fallback");
  if(isolated){
    auto name=L"Miro-Test-Panel-"+std::to_wstring(GetCurrentProcessId());
    HDESK desktop=CreateDesktopW(name.c_str(),nullptr,nullptr,0,GENERIC_ALL,nullptr);
    if(!desktop || !SetThreadDesktop(desktop))return 27;
  }
  CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);
  _Module.Init(nullptr,GetModuleHandle(nullptr));
  Gdiplus::GdiplusStartupInput startup;
  ULONG_PTR token;
  Gdiplus::GdiplusStartup(&token,&startup,nullptr);
  HWND parent=CreateWindowExW(WS_EX_TOPMOST|WS_EX_NOACTIVATE|WS_EX_TOOLWINDOW,L"STATIC",L"",
     WS_POPUP|SS_WHITERECT,100,140,1480,540,nullptr,nullptr,GetModuleHandle(nullptr),nullptr);
  if (!parent) return 2;
  UI ui;
  auto& style=ui.style();
  style.layout_type=UIStyle::LAYOUT_HORIZONTAL;
  style.font_face=L"Microsoft YaHei UI";style.font_point=11;
  style.comment_font_face=style.font_face;style.comment_font_point=9;
  style.label_font_face=L"Segoe UI";style.label_font_point=10;
  style.label_text_format=L"%s";style.mark_text=L"";
  style.inline_preedit=true;style.client_caps=INLINE_PREEDIT_CAPABLE;
  style.hover_type=UIStyle::SEMI_HILITE;style.paging_on_scroll=true;
  style.max_width=1080;style.hilite_spacing=4;style.spacing=8;style.candidate_spacing=39;
  style.margin_x=14;style.margin_y=7;style.hilite_padding_x=11;style.hilite_padding_y=4;
  style.round_corner=4;style.round_corner_ex=8;style.border=1;
  style.shadow_radius=7;style.shadow_offset_y=3;style.shadow_color=0x28000000;
  style.candidate_text_color=style.text_color=style.hilited_text_color=style.hilited_candidate_text_color=0xff191919;
  style.label_text_color=style.hilited_label_text_color=0xff505050;
  style.hilited_back_color=style.hilited_candidate_back_color=0xffefefef;
  style.hilited_mark_color=0xffc06700;style.border_color=0xffe5e5e5;
  style.back_color=0xfff9f9f9;style.prevpage_color=0xffaaaaaa;style.nextpage_color=0xff191919;
  Context ctx;
  Status status;status.composing=true;
  ctx.cinfo.totalPages=2;
  for(auto word:{L"试试",L"实时",L"事实",L"实施",L"适时",L"时时",L"实事"}){
    ctx.cinfo.candies.emplace_back(word);
    ctx.cinfo.labels.emplace_back(std::to_wstring(ctx.cinfo.candies.size()));
    ctx.cinfo.comments.emplace_back();
  }
  ctx.preedit.str=L"shi shi";ctx.preedit.attributes.emplace_back(0,7,HIGHLIGHTED);
  ctx.miroRevision=1;
  int pick=-1, page=0;
  ui.SetUICallBack([&](size_t* select,size_t*,bool* next,bool*){
    if(select)pick=static_cast<int>(*select);
    if(next)page=*next?1:-1;
  });
  if(!ui.Create(parent))return 3;
  HWND hwnd=ui.hwnd();

  ui.Update(ctx,status);
  ui.UpdateInputPosition(RECT{200,185,202,207});
  ShowWindow(parent,SW_SHOWNOACTIVATE);
  ui.Show();

  if(!hwnd)return 4;
  SetWindowPos(hwnd,HWND_TOPMOST,170,200,0,0,SWP_NOACTIVATE|SWP_NOSIZE);
  const int dpi=argc>2 && _wtoi(argv[2])>0?_wtoi(argv[2]):GetDpiForWindow(hwnd);
  capture(hwnd,parent,dir/L"inline.png",dpi);
  auto layered=[&](){return !!(GetWindowLongPtr(hwnd,GWL_EXSTYLE)&WS_EX_LAYERED);};
  if((isolated || failPresent) && !layered())return 28;
  auto client=[&](){RECT r{};GetClientRect(hwnd,&r);return r;};
  auto dp=[&](int n){return MulDiv(n,dpi,96);};
  auto px=[&](int n){return n*dpi/96;};
  const int shadow=2*px(7)-px(7)/2+2*px(1);
  auto toolbar=[&](){return client().right-shadow-dp(110)-(px(14)-px(11));};
  auto click=[&](int x,int y){
    SendMessageW(hwnd,WM_LBUTTONDOWN,MK_LBUTTON,MAKELPARAM(x,y));
    SendMessageW(hwnd,WM_LBUTTONUP,0,MAKELPARAM(x,y));
    pump();
  };
  const auto single=client();
  const int y=single.bottom/2;
  // Compare the visible body; the outer window also contains the configured shadow.
  int shadowY=shadow+px(3);
  if(dpi==96 && (single.right-2*shadow!=683 || single.bottom-2*shadowY!=35))return 10;
  if(single.bottom-2*shadowY > dp(40))return 10;
  click(dp(48),y);
  if(pick!=0)return 11;
  auto ni=ctx;
  ni.preedit.str=L"ni";
  ni.preedit.attributes[0].range.end=2;
  const wchar_t* words[]={L"你",L"尼",L"拟",L"妮",L"泥",L"倪",L"逆"};
  for(int i=0;i<7;++i)ni.cinfo.candies[i].str=words[i];
  if(failPresent && !SetPropW(hwnd,L"MiroTestRejectFrame",HANDLE(1)))return 29;
  ui.Update(ni,status);
  if(failPresent)RemovePropW(hwnd,L"MiroTestRejectFrame");
  capture(hwnd,parent,dir/L"ni.png",dpi);
  if((isolated || failPresent) && layered()==failPresent)return 30;
  const auto normal=client();
  if(normal.bottom!=single.bottom || (dpi==96 && normal.right-2*shadow!=578))return 12;
  click(toolbar()+dp(14),y);
  if(page!=0)return 13;
  click(toolbar()+dp(39),y);
  if(page!=1)return 14;
  ni.cinfo.currentPage=1;ni.cinfo.is_last_page=true;
  ui.Update(ni,status);pump();
  click(toolbar()+dp(14),y);
  if(page!=-1)return 15;
  click(toolbar()+dp(39),y);
  if(page!=-1)return 16;
  const auto file=dir/L"MiroPinyin/data/miro_words.tsv";
  click(toolbar()+dp(68),y);
  std::ifstream saved(file,std::ios::binary);
  std::string row;
  if(!std::getline(saved,row) || row!=u8"你\tni\t10")return 17;
  saved.close();
  // The settings editor owns the same lock from comparison through replacement.
  // APPDATA above points only at this newly created synthetic candidate fixture.
  auto lockFile=file;lockFile+=L".lock";
  HANDLE wordsLock=CreateFileW(lockFile.c_str(),GENERIC_READ|GENERIC_WRITE,0,
                               nullptr,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,nullptr);
  if(wordsLock==INVALID_HANDLE_VALUE)return 34;
  click(toolbar()+dp(68),y);
  CloseHandle(wordsLock);
  auto favoriteIntact=[&](){
    std::ifstream check(file,std::ios::binary);
    std::string actual,extra;
    return std::getline(check,actual)&&actual==row&&!std::getline(check,extra);
  };
  if(!favoriteIntact())return 35;
  // A failed native replacement must leave the existing favorite intact.
  HANDLE protectedWords=CreateFileW(file.c_str(),GENERIC_READ,FILE_SHARE_READ,
                                    nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);
  if(protectedWords==INVALID_HANDLE_VALUE)return 36;
  click(toolbar()+dp(68),y);
  CloseHandle(protectedWords);
  if(!favoriteIntact())return 37;
  click(toolbar()+dp(68),y);
  if(fs::file_size(file)!=0)return 18;
  click(toolbar()+dp(97),y);
  if(client().bottom<=normal.bottom)return 19;
  capture(hwnd,parent,dir/L"expanded.png",dpi);
  click(toolbar()+dp(97),y);
  if(client().bottom!=normal.bottom)return 20;
  ni.cinfo.highlighted=4;ui.Update(ni,status);pump();
  if(client().right!=normal.right)return 21;
  capture(hwnd,parent,dir/L"selected.png",dpi);
  ctx.miroFallback=true;
  ctx.aux.str=ctx.preedit.str;
  ui.Update(ctx,status);
  capture(hwnd,parent,dir/L"fallback.png",dpi);
  if(client().bottom<=single.bottom)return 22;
  click(shadow+px(14)+dp(7),(client().bottom-single.bottom)/2+dp(20));
  if((static_cast<unsigned>(pick)&0xffff0000u)!=0x80010000u)return 23;
  ctx.miroFallback=false;ctx.aux.clear();
  ui.Update(ctx,status);pump();
  if(client().bottom!=single.bottom)return 24;
  style.back_color=0xff2c2c2c;style.border_color=0xff383838;
  style.hilited_candidate_back_color=0xff3c3c3c;
  style.candidate_text_color=style.hilited_text_color=style.text_color=0xfff5f5f5;
  style.hilited_candidate_text_color=style.label_text_color=style.hilited_label_text_color=0xffffffff;
  style.hilited_mark_color=0xffffcd60;
  ui.Update(ni,status);capture(hwnd,parent,dir/L"dark.png",dpi);
  if(isolated){
    for(int i=0;i<48;++i){
      ni.miroRevision++;
      ui.Update(i%3==0?ctx:ni,status);
      const auto size=client();
      if(size.right!=(i%3==0?single.right:normal.right) ||
         size.bottom!=single.bottom || layered()==failPresent)return 31;
    }
    ui.Refresh();
    pump();
    if(!IsWindowVisible(hwnd) || GetForegroundWindow()==hwnd)return 32;
  }
  ui.Hide();ui.Destroy(true);
  puts("PASS single row, selection, paging, favourite toggle, expand/collapse, preedit hit and dark theme");
  DestroyWindow(parent);
  Gdiplus::GdiplusShutdown(token);_Module.Term();CoUninitialize();
}
