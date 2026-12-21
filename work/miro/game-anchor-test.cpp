#include <windows.h>
#include <cassert>
#include "../weasel-0.17.4/include/MiroGame.h"

int main() {
  assert(!MiroGameWindow());
  for (RECT area : {RECT{0,0,1920,1080},RECT{-2560,-360,0,1080},RECT{1920,0,5760,2160}}) {
    RECT caret{area.left+150,area.bottom-140,area.left+151,area.bottom-120};
    RECT result=MiroGameAnchor(area,caret,true);
    assert(EqualRect(&result,&caret));
    RECT fallback=MiroGameAnchor(area,caret,false);
    assert(fallback.left>area.left && fallback.left<area.left+(area.right-area.left)/8);
    assert(fallback.top>area.top+(area.bottom-area.top)*3/4 && fallback.bottom<area.bottom);
    for (RECT bad : {RECT{},RECT{area.right,20,area.right+3,40},RECT{area.left,area.top-30,area.left+3,area.top-1},RECT{area.left+10,area.top,area.left+11,area.bottom}}) {
      result=MiroGameAnchor(area,bad,true);
      assert(EqualRect(&result,&fallback));
    }
  }
}
