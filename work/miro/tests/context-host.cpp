// Compile the real edit-session / range-handling code against a deterministic
// TSF host. Never register a TIP, inspect real windows or inject keystrokes.
#include <windows.h>
#include <cstdio>
#include <string>
#include <memory>
#include <algorithm>
#include <deque>
#include <vector>
#include <functional>
using TfEditCookie = DWORD;
constexpr int TF_DEFAULT_SELECTION=0,TF_ES_ASYNCDONTCARE=0,TF_ES_READWRITE=6,TF_ES_SYNC=1,TF_ES_READ=2;
constexpr int TF_ANCHOR_START=0,TF_ANCHOR_END=1,TF_AE_NONE=0,TF_GTP_INCL_TEXT=1;
constexpr HRESULT TF_S_ASYNC=0x00040300;
constexpr auto kMiroBusy=L"Local\\Miro.TestFixture.Pending";
static HWND focus=(HWND)1;
static ULONGLONG now=10000;
#define GetTickCount64() now
#define GetFocus() focus
struct Ref {
  ULONG refs=1;
  void AddRef(){++refs;}
  void Release(){--refs;}
};
template<class T> struct com_ptr {
  T* p=nullptr;
  com_ptr(T* v=nullptr):p(v){if(p)p->AddRef();}
  com_ptr(const com_ptr& rhs):com_ptr(rhs.p){}
  ~com_ptr(){if(p)p->Release();}
  void Attach(T* v){if(p)p->Release();p=v;}
  operator T*() const{return p;}
  T* operator->() const{return p;}
  T** operator&(){return &p;}
  com_ptr& operator=(T* v){ if(v)v->AddRef();Attach(v);return *this; }
  com_ptr& operator=(const com_ptr& v){return *this=v.p;}
};
struct ITfRange : Ref {
  std::wstring text;
  bool failWrite=false, failRead=false, selected=false, moved=false, append=false;
  int writes=0;
  LONG shift=0; ULONG read=0;
  HRESULT SetText(DWORD,int,const wchar_t* s,LONG n){
    if(failWrite)return E_FAIL;
    ++writes;if(append)text.append(s,n);else text.assign(s,n);return S_OK;
  }
  HRESULT IsEmpty(DWORD,BOOL* result){*result=!selected;return S_OK;}
  HRESULT Collapse(DWORD,int){return S_OK;}
  HRESULT Clone(ITfRange** dest){*dest=this;AddRef();return S_OK;}
  HRESULT ShiftStart(DWORD,LONG delta,LONG* count,void*){
    *count=shift=(std::max)(delta,-static_cast<LONG>(text.size()));return S_OK;
  }
  HRESULT GetText(DWORD,DWORD,WCHAR* out,ULONG n,ULONG* done){
    read=n;if(failRead)return E_FAIL;
    *done=(std::min)(ULONG(-shift),n);text.copy(out,*done,text.size()-*done);return S_OK;
  }
  HRESULT CompareStart(DWORD,ITfRange*,int,LONG* n){*n=moved?1:0;return S_OK;}
  HRESULT CompareEnd(DWORD,ITfRange*,int,LONG* n){*n=0;return S_OK;}
};
struct TF_SELECTION{ITfRange* range;struct{int ase;BOOL fInterimChar;}style;};
struct ITfComposition : Ref {
  ITfRange* range;
  HRESULT GetRange(ITfRange** out){*out=range;range->AddRef();return S_OK;}
};
struct IEnumTfRanges:Ref {
  ITfRange* range;
  int count=0;
  HRESULT Next(int,ITfRange** val,ULONG*){
    if(count--<=0)return S_FALSE;
    *val=range;range->AddRef();return S_OK;
  }
};
struct ITfEditRecord {
  BOOL changed=true, text=false, multiple=false;
  IEnumTfRanges changes;
  HRESULT GetSelectionStatus(BOOL* value){*value=changed;return S_OK;}
  HRESULT GetTextAndPropertyUpdates(int,void*,int,IEnumTfRanges** out){
    if(!text)return E_FAIL;
    changes.count=multiple?2:1;*out=&changes;changes.AddRef();return S_OK;
  }
};
struct ITfContext;
struct WeaselTSF;
struct CEditSession {
  WeaselTSF* _pTextService;
  ITfContext* _pContext;
  int refs=1;
  CEditSession(WeaselTSF* t,ITfContext* c):_pTextService(t),_pContext(c){}
  virtual HRESULT __stdcall DoEditSession(TfEditCookie)=0;
  virtual ~CEditSession()=default;
  void AddRef(){++refs;}
  void Release(){if(!--refs)delete this;}
};
struct ITfContext : Ref {
  ITfRange range;
  bool allowed=true, refused=false, delayed=false, failSelect=false, noSelection=false, interim=false;
  HRESULT editResult=S_OK;
  HRESULT RequestEditSession(int,WeaselTSF*,int,HRESULT* result){
    *result=editResult;
    return refused?E_FAIL:S_OK;
  }
  std::deque<CEditSession*> callbacks;
  HRESULT RequestEditSession(int,CEditSession* action,int,HRESULT* result){
    if(refused)return E_FAIL;
    if(delayed||editResult==TF_S_ASYNC){action->AddRef();callbacks.push_back(action);*result=TF_S_ASYNC;}
    else if(editResult!=S_OK)*result=editResult;
    else *result=action->DoEditSession(1);
    return S_OK;
  }
  void complete(){auto callback=callbacks.front();callbacks.pop_front();callback->DoEditSession(1);callback->Release();}
  ~ITfContext(){while(!callbacks.empty()){callbacks.front()->Release();callbacks.pop_front();}}
  HRESULT GetSelection(DWORD,int,int,TF_SELECTION* sel,ULONG* n){
    if(noSelection)return E_FAIL;
    sel->range=&range;sel->style.fInterimChar=interim;range.AddRef();*n=1;return S_OK;
  }
  HRESULT SetSelection(DWORD,int,TF_SELECTION*){return failSelect?E_FAIL:S_OK;}
};
struct WeaselTSF:Ref {
  DWORD _tfClientId=1;
  com_ptr<ITfContext> _pEditSessionContext;
  BOOL _async_edit=FALSE;
  void _UpdateComposition(com_ptr<ITfContext>);
  std::vector<std::wstring> applied;
  HRESULT _ApplyCompositionResponse(TfEditCookie,ITfContext*,std::wstring& response){applied.push_back(response);return S_OK;}
  ITfComposition* _pComposition=nullptr;
  bool _IsComposing()const{return _pComposition!=nullptr;}
  void _EndComposition(ITfContext*,bool){_pComposition=nullptr;}
  BOOL _InsertText(com_ptr<ITfContext>,const std::wstring&,DWORD commitId=0);
  STDMETHODIMP OnEndEdit(ITfContext*,TfEditCookie,ITfEditRecord*);
  void MiroUnadvise(){}
  struct{
    std::wstring response=L"action=status\n.\n";
    bool GetResponseData(const std::function<bool(LPWSTR,DWORD)>& fn){return fn(response.data(),static_cast<DWORD>(response.size()));}
    int clears=0,erased=0;
    std::vector<DWORD> commits;
    void ConfirmCommit(DWORD id){commits.push_back(id);}
    void FocusOut(){++clears;}
    void ConfirmErase(DWORD size){erased+=size;}
  }m_client;
#include "context-state.inc"
};
static bool MiroTextScope(ITfContext* c,TfEditCookie,HWND h){return c&&h&&h==focus&&c->allowed&&!c->noSelection;}
#include "context-code.inc"
int failures=0;
static void expect(bool ok,const char* name){
  if(!ok){printf("FAIL %s\n",name);++failures;}
}
int main(){
  for(int mode=0;mode<=15;++mode){
    ITfContext host;
    ITfComposition composition;
    composition.range=&host.range;
    WeaselTSF ts;
    ts._pComposition=&composition;
    ts._miroFocus=focus;
    ts._miroContext=&host;
    expect(ts._InsertText(&host,L"背景"),"initial commit");
    ts._pComposition=nullptr;
    ts._miroTail=host.range.text=L"调整背景";
    ITfEditRecord ev;
    ev.text=true;
    ev.changes.range=&host.range;
    if(mode==15){
      // A different caret can have the same short text on its left.
      ev.text=false;
      ts.OnEndEdit(&host,1,&ev);
      expect(!ts.MiroBeginErase(&host),"moved caret with identical suffix");
      continue;
    }
    if(mode==1)host.range.selected=true;
    if(mode==2)host.allowed=false;
    if(mode==3)host.refused=true;
    if(mode==4)host.delayed=true;
    if(mode==5)now+=6000;
    host.range.read=0;
    if(mode>=1&&mode<=5){
      expect(!ts.MiroBeginErase(&host),"deny unsafe preflight");
      ts._ResetMiroContext();
      if(mode==4)host.complete();
      expect(!ts._miroErase&&!ts.m_client.erased&&!host.range.read,"private, stale or selected");
      continue;
    }
    expect(ts.MiroBeginErase(&host),"first backspace");
    host.range.text.pop_back();
    if(mode==6)ev.text=false;
    if(mode==7)ev.multiple=true;
    if(mode==8)host.range.text=L"另一处";
    if(mode==9)host.range.moved=true;
    if(mode==10)host.range.selected=true;
    if(mode==11)host.allowed=false;
    if(mode==12)host.range.failRead=true;
    if(mode==13)now+=6000;
    if(mode==14)host.interim=true;
    ts.OnEndEdit(&host,1,&ev);
    expect(!ts.m_client.erased&&!ts._miroErase,"no partial confirmation");
    if(mode==0){
      expect(ts.MiroBeginErase(&host),"second backspace");
      host.range.text.pop_back();
      ts.OnEndEdit(&host,1,&ev);
      expect(ts.m_client.erased==2&&ts._miroTail==L"调整","whole deletion");
      expect(!ts.MiroBeginErase(&host),"no second confirmation");
    }else expect(ts.m_client.clears==1,"invalid deletion resets context");
    expect(host.range.refs==1,"deletion ranges released");
  }
  for(int mode=0;mode<17;++mode){
    ITfContext host;
    ITfComposition composition;
    composition.range=&host.range;
    WeaselTSF ts;
    ts._pComposition=&composition;
    ts._miroFocus=focus;
    ts._miroContext=&host;
    host.range.failWrite=mode==1;
    host.refused=mode==2;
    host.delayed=mode==3||mode==4;
    host.failSelect=mode==5;
    auto ok=ts._InsertText(&host,mode==9?L"一二三四五六七八九十十一十二":L"普通输入");
    if(mode==1||mode==2||mode==5){
      expect(!ok&&ts.m_client.clears==1,mode==1?"write rejection":mode==2?"session rejection":"selection failure");
      continue;
    }
    if(mode==3){host.range.failWrite=true;host.complete();expect(ok&&ts.m_client.clears==1,"async rejection");continue;}
    if(mode==4){
      ts._ResetMiroContext();ts._miroFocus=focus;ts._miroContext=&host;
      host.range.failWrite=false;host.range.text=L"unchanged";
      host.complete();expect(ts.m_client.clears==1&&host.range.text==L"unchanged"&&!host.range.writes,"late callback ignored before SetText");continue;
    }
    ITfEditRecord ev;ev.changes.range=&host.range;
    if(mode==12||mode==13){
      host.range.read=0;
      host.allowed=mode!=12;
      host.noSelection=mode==13;
      ts.OnEndEdit(&host,1,&ev);
      expect(!host.range.read&&ts.m_client.clears==1,mode==12?"scope changed during composition":"selection lost during composition");
      continue;
    }
    if(mode>=14){
      host.refused=mode==14;
      host.editResult=mode==15?E_FAIL:TF_S_ASYNC;
      ts._UpdateComposition(&host);
      expect(ts.m_client.clears==(mode!=16)&&!!ts._async_edit==(mode==16),"outer edit status");
      continue;
    }
    if(mode==6){ts.OnEndEdit(&host,1,&ev);expect(host.range.refs==1,"selection release");continue;}
    if(mode==9){expect(host.range.read==12&&!ts.m_client.clears,"bounded comparison");continue;}
    ts._pComposition=nullptr;
    host.range.read=0;
    if(mode==7){host.allowed=false;ev.changed=false;ev.text=true;}
    if(mode==8)host.range.failRead=true;
    if(mode==10)host.range.selected=true;
    if(mode==11){ev.changed=false;ev.text=true;host.range.text=L"替换";}
    ts.OnEndEdit(&host,1,&ev);
    if(mode==7){expect(!host.range.read&&ts.m_client.clears==1,"private or unknown");continue;}
    if(mode==8){expect(ts.m_client.clears==1,"unreadable range");continue;}
    if(mode==10){expect(!host.range.read&&ts.m_client.clears==1,"selected replacement");continue;}
    if(mode==11){expect(ts.m_client.clears==1,"paste without selection event");continue;}
    expect(ok&&ts.m_client.clears==0,"retain matching text");
    host.range.text=L"其他文字";ts.OnEndEdit(&host,1,&ev);
    expect(ts.m_client.clears==1,"caret moved or replaced");
  }
  // Commit acknowledgements are emitted only after the retained edit session
  // successfully writes and verifies the same eligible field, not on enqueue.
  for(int mode=0;mode<6;++mode){
    ITfContext host;ITfComposition composition;composition.range=&host.range;
    WeaselTSF ts;ts._pComposition=&composition;ts._miroFocus=focus;ts._miroContext=&host;
    host.delayed=true;
    expect(ts._InsertText(&host,L"\u7532",101)&&ts.m_client.commits.empty(),"no ACK while pending");
    if(mode==0){
      host.range.append=true;
      expect(ts._InsertText(&host,L"\u4e59",102),"second same-field queued commit");
      host.complete();host.complete();
      expect(host.range.text==L"\u7532\u4e59"&&host.range.writes==2&&ts.m_client.commits==std::vector<DWORD>{101,102},"both rapid same-field commits written and ACKed in order");
    }else if(mode==1){
      host.allowed=false;
      host.complete();
      expect(host.range.writes==0&&ts.m_client.commits.empty(),"changed scope before callback never writes or ACKs");
    }else if(mode==2){
      host.range.failWrite=true;host.complete();
      expect(host.range.writes==0&&ts.m_client.commits.empty(),"rejected host edit never ACKs");
    }else if(mode==3){
      host.range.text=L"unchanged";ts._ResetMiroContext();
      host.complete();expect(host.range.text==L"unchanged"&&ts.m_client.commits.empty(),"focus-boundary callback ignored");
    }else if(mode==4){
      // A synchronous scope read may be temporarily unavailable. Clear
      // learning, but permit the ordinary queued edit if callback scope matches.
      expect(!ts.MiroVerifyScope(&host),"unconfirmed scope cannot retain local context");
      ts._ResetMiroContext(false);host.complete();host.complete();
      expect(host.range.writes==1&&ts.m_client.commits.empty(),"valid write survives fail-closed learning preflight");
    }else{
      ITfEditRecord ev;ev.changed=false;ev.text=false;host.allowed=false;
      ts.OnEndEdit(&host,1,&ev);host.complete();
      expect(!ts._miroFocus&&host.range.writes==0&&ts.m_client.commits.empty(),"property-only scope transition invalidates pending edit");
    }
  }
  for(int readable=0;readable<=1;++readable){
    ITfContext host;ITfComposition composition;composition.range=&host.range;
    WeaselTSF ts;ts._pComposition=&composition;host.delayed=true;host.allowed=false;
    expect(ts._InsertText(&host,L"ordinary",201),"queue ordinary untracked text");
    host.allowed=readable!=0;host.complete();
    expect(host.range.text==L"ordinary"&&host.range.writes==1&&ts.m_client.commits.empty()&&!ts._miroPendingWrites,"untracked ordinary text survives scope readability change without ACK");
  }
  for(int mode=0;mode<3;++mode){
    ITfContext host;WeaselTSF ts;host.delayed=true;
    ts._miroFocus=focus;ts._miroContext=&host;
    const std::wstring first=L"action=commit\ncommit=first\n.\n",second=L"action=commit\ncommit=second\n.\n";
    ts.m_client.response=first;ts._UpdateComposition(&host);
    if(mode==0){
      ts.m_client.response=second;ts._UpdateComposition(&host);
      ts.m_client.response=L"unrelated ACK/IPC bytes";
      host.complete();host.complete();
      expect(ts.applied==std::vector<std::wstring>{first,second},"queued outer edits retain their own responses despite overwritten pipe buffer");
    }else if(mode==1){
      ITfContext other;other.delayed=true;
      ts.m_client.response=second;ts._UpdateComposition(&other);
      host.complete();other.complete();
      expect(ts.applied==std::vector<std::wstring>{second},"outer callback from previous context ignored");
    }else{
      host.allowed=false;host.complete();
      expect(ts.applied.empty(),"outer snapshot cannot apply after scope becomes sensitive");
    }
  }
  if(!failures)puts("PASS same caret, changed text, denied scope, read failures, async and refused edits, selection release, verified deletion, scope transitions, queued commits and ACKs, bound response snapshots");
  return failures!=0;
}
