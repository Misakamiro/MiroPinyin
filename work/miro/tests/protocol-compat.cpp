#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <WeaselIPC.h>
#include <PipeChannel.h>
#include <iostream>
#include <string>
#include <cstring>
#include <cassert>

using namespace weasel;
static std::wstring Endpoint() {
  wchar_t value[128]{};
  DWORD n=GetEnvironmentVariableW(L"MIRO_TEST_PIPE",value,128);
  const std::wstring pipe(value,n<128?n:0);
  if (pipe.rfind(L"\\\\.\\pipe\\Miro-Test-protocol-",0)!=0) std::abort();
  return pipe;
}
static bool Check(bool pass,const char* where) {
  if (!pass) std::cerr<<"FAIL "<<where<<" err="<<GetLastError()<<"\n";
  return pass;
}
#ifdef MIRO_FIXTURE_SERVER
#include <MiroProtocol.h>
static HANDLE NewPipe(const std::wstring& endpoint) {
  return CreateNamedPipeW(endpoint.c_str(), PIPE_ACCESS_DUPLEX,
      PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
      4, 65536, 65536, 0, nullptr);
}
struct FixtureServer : PipeChannel<DWORD,PipeMessage> {
  FixtureServer():PipeChannel(Endpoint()){}
  bool exchange(HANDLE pipe,MiroConnectionBinding& binding,DWORD session) {
    PipeMessage msg{};
    _Receive(pipe,&msg,sizeof(msg)); std::cerr << "recv "<<msg.Msg<<" "<<msg.wParam<<" "<<msg.lParam<<" bytes="<<ReceivedBodyBytes()<<" bound="<<binding.session<<std::endl;
    DWORD result=0;
    if(msg.Msg==WEASEL_IPC_START_SESSION) {
      std::array<wchar_t,WEASEL_IPC_BUFFER_LENGTH> body{};
      WORD protocol=MiroNegotiateProtocol(msg.wParam,msg.lParam);
      if(protocol && MiroHandshakeBody(ReceivedBody(),ReceivedBodyBytes(),body)) {
        binding={session,protocol};
        result=session;
        *this << L"action=status\nstatus.ascii_mode=0\n.\n";
      }
    } else if(binding.Allows(msg)) {
      if(msg.Msg==WEASEL_IPC_ECHO) result=binding.session;
      if(msg.Msg==WEASEL_IPC_PROCESS_KEY_EVENT) {
        result=1;
        *this << L"action=commit\ncommit=ordinary\n.\n";
      }
      if(msg.Msg==WEASEL_IPC_END_SESSION) binding.Clear();
    }
    std::cerr << "send "<<result<<std::endl; _Send(pipe,result);
    if (msg.Msg==WEASEL_IPC_CONFIRM_ERASE && result!=0) return false;
    return true;
  }
};
static bool Accept(HANDLE pipe) {
  return ConnectNamedPipe(pipe,nullptr) || GetLastError()==ERROR_PIPE_CONNECTED;
}
int main(){
  const auto endpoint=Endpoint();
  const auto p1=NewPipe(endpoint), p2=NewPipe(endpoint), p3=NewPipe(endpoint), p4=NewPipe(endpoint);
  if(!Check(p1!=INVALID_HANDLE_VALUE && p2!=INVALID_HANDLE_VALUE && p3!=INVALID_HANDLE_VALUE && p4!=INVALID_HANDLE_VALUE,"new unique pipes")) return 1;
  if(!Check(MiroNegotiateProtocol(MAKELONG(1,1),MiroBuildId(1,6,0))==1 &&
      MiroNegotiateProtocol(MAKELONG(1,1),MiroBuildId(1,6,2))==1 &&
      MiroNegotiateProtocol(MAKELONG(2,2),MiroBuildId(1,6,3))==2 &&
      !MiroNegotiateProtocol(MAKELONG(1,2),MiroBuildId(1,6,2)) &&
      !MiroNegotiateProtocol(MAKELONG(1,1),MiroBuildId(1,5,9)) &&
      !MiroNegotiateProtocol(MAKELONG(1,1),MiroBuildId(1,6,3)) &&
      !MiroNegotiateProtocol(MAKELONG(2,2),MIRO_TEST_CURRENT_BUILD+1), "strict negotiation"))return 2;
  std::array<wchar_t,WEASEL_IPC_BUFFER_LENGTH> body{};
  if(!Check(!MiroHandshakeBody("",0,body) && !MiroHandshakeBody("x",1,body),"truncated body"))return 3;
  MiroConnectionBinding stale{100,1}, fresh{101,2};
  if(!Check(!stale.Allows({WEASEL_IPC_CONFIRM_ERASE,1,100}) &&
       !stale.Allows({WEASEL_IPC_CONFIRM_COMMIT,1,100}) &&
       !stale.Allows({WEASEL_IPC_PROCESS_KEY_EVENT,0,101}) &&
       fresh.Allows({WEASEL_IPC_CONFIRM_COMMIT,1,101}) &&
       !fresh.Allows({WEASEL_IPC_CONFIRM_COMMIT,1,100}),"binding and capability gates"))return 4;
  FixtureServer server;
  // Six requests: session, Echo, FocusIn, key, ConfirmErase, FocusOut.
  if(!Check(Accept(p1),"first accept"))return 5;
  MiroConnectionBinding first{};
  for (int i=0;i<6;i++) if(!server.exchange(p1,first,100))return 6;
  if(!Check(first.session==100 && first.protocol==1,"legacy connection"))return 7;
  DisconnectNamedPipe(p1);CloseHandle(p1);
  // A stale Echo retried on a different accepted pipe cannot reach session 100.
  if(!Check(Accept(p2),"stale accept"))return 8;
  MiroConnectionBinding second{};
  try { for(;;) if(!server.exchange(p2,second,101))return 9; } catch (...) {}
  if(!Check(!second.session,"stale commands remain unbound"))return 10;
  DisconnectNamedPipe(p2);CloseHandle(p2);
  // Natural old-client disconnect/Connect/StartSession (same old module).
  if(!Check(Accept(p3),"reconnect accept"))return 11;
  MiroConnectionBinding third{};
  for(int i=0;i<7;i++) if(!server.exchange(p3,third,101))return 12;
  if(!Check(!third.session,"graceful close unbinds"))return 13;
  DisconnectNamedPipe(p3);CloseHandle(p3);
  if(!Check(Accept(p4),"raw old transport accept"))return 14;
  MiroConnectionBinding fourth{};
  for(int i=0;i<6;i++) if(!server.exchange(p4,fourth,102))return 15;
  if(!Check(!fourth.session,"new protocol graceful close"))return 16;
  DisconnectNamedPipe(p4);CloseHandle(p4);
  std::cout<<"PASS private Windows pipe, exact historical wire client, stale Echo and fresh session\n";
}
#else
int main(){
  // Endpoint is injected into a disposable copy of the exact old header.
  (void)Endpoint();
  Client client;
  if(!Check(client.Connect(),"old Connect"))return 21;
  auto commit=[&](){
    client.FocusIn(0x4d13);
    if(!Check(client.ProcessKeyEvent(KeyEvent(' ',0)),"old key"))return false;
    bool text=false;
    const auto received=client.GetResponseData([&](LPWSTR buffer,DWORD len){
      const std::wstring body(buffer,wcsnlen_s(buffer,len));
      text=body.find(L"commit=ordinary\n")!=std::wstring::npos && body.find(L"commit.miro=")==std::wstring::npos;
      return text;
    });
    client.ConfirmErase(1);client.FocusOut();
    return Check(received&&text,"old response");
  };
  client.StartSession();
  if(!Check(client.Echo(),"first Echo")||!commit())return 22;
  // Server has closed its accepted handle after replying to FocusOut.
  Sleep(100);
  if(!Check(!client.Echo(),"stale Echo rejected"))return 23;
  client.Disconnect();
  if(!Check(client.Connect(),"same old client reconnect"))return 24;
  client.StartSession();
  if(!Check(client.Echo(),"fresh Echo")||!commit())return 25;
  client.Disconnect();
  // The first failed Echo may have hit a broken handle, not the new server.
  // Exercise a stale Echo and invalid handshake over the same actual old
  // transport on a definitely fresh pipe, then negotiate the current wire.
  PipeChannel<PipeMessage> raw(Endpoint());
  if(!Check(raw.Connect(),"raw fresh pipe"))return 26;
  PipeMessage msg{WEASEL_IPC_ECHO,0,100};
  if(!Check(raw.Transact(msg)==0,"unbound stale Echo"))return 27;
  msg={WEASEL_IPC_START_SESSION,MAKELONG(1,1),1054720};
  raw << L"bad";
  if(!Check(raw.Transact(msg)==0,"malformed body rejected"))return 28;
  auto request=[&](){raw << L"action=session\nsession.client_app=legacy.exe\nsession.client_type=tsf\n.\n";};
  request(); msg={WEASEL_IPC_START_SESSION,MAKELONG(1,2),1054720};
  if(!Check(raw.Transact(msg)==0,"range rejected"))return 29;
  request(); msg={WEASEL_IPC_START_SESSION,MAKELONG(2,2),MIRO_TEST_CURRENT_BUILD};
  if(!Check(raw.Transact(msg)==102,"modern contract accepted"))return 30;
  msg={WEASEL_IPC_ECHO,0,101};
  if(!Check(raw.Transact(msg)==0,"cross-session stale Echo"))return 31;
  msg={WEASEL_IPC_END_SESSION,0,102}; raw.Transact(msg);raw.Disconnect();
  std::cout<<"PASS historical ClientImpl reconnect and ordinary commit\n";
}
#endif
