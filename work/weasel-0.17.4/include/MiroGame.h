#pragma once

inline HWND MiroGameWindow() {
  static const bool game = [] {
    wchar_t path[MAX_PATH] = {};
    if (!GetModuleFileNameW(nullptr, path, MAX_PATH) || path[MAX_PATH-1]) return false;
    const wchar_t* base = wcsrchr(path, L'\\');
    return base && (!_wcsicmp(base+1,L"cs2.exe") || !_wcsicmp(base+1,L"valorant-win64-shipping.exe"));
  }();
  if (!game) return nullptr;
  HWND hwnd = ::GetForegroundWindow();
  DWORD pid = 0;
  ::GetWindowThreadProcessId(hwnd, &pid);
  return pid == ::GetCurrentProcessId() ? hwnd : nullptr;
}

inline bool MiroGameArea(HWND hwnd, RECT& area) {
  if (!hwnd || !::GetClientRect(hwnd,&area) || ::IsRectEmpty(&area)) return false;
  POINT origin = {};
  if (!::ClientToScreen(hwnd,&origin)) return false;
  ::OffsetRect(&area,origin.x,origin.y);
  return true;
}

inline RECT MiroGameAnchor(RECT area, RECT caret, bool valid) {
  if (valid && caret.bottom>=caret.top && caret.bottom-caret.top<128 &&
      (caret.left || caret.top) && caret.left>=area.left && caret.left<area.right &&
      caret.top>=area.top && caret.bottom<area.bottom) {
    if (caret.bottom==caret.top) ++caret.bottom;
    return caret;
  }
  LONG x=area.left+(area.right-area.left)/32;
  LONG y=area.bottom-(area.bottom-area.top)/6;
  return RECT{x,y,x+1,y+1};
}
