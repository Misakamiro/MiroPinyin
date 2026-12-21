#include "stdafx.h"
#include "WeaselTSF.h"
#include "CandidateList.h"
#include "ResponseParser.h"
#include <initguid.h>
#include <inputscope.h>

static bool MiroTextScope(ITfContext* context, TfEditCookie cookie, HWND focus) {
  if (!context || !focus || (GetWindowLongPtr(focus, GWL_STYLE) & ES_PASSWORD)) return false;
  TF_STATUS status = {};
  if (FAILED(context->GetStatus(&status)) || (status.dwDynamicFlags & TF_SD_READONLY)) return false;
  com_ptr<ITfReadOnlyProperty> prop;
  if (context->GetAppProperty(GUID_PROP_INPUTSCOPE, &prop) != S_OK || !prop) return false;
  TF_SELECTION sel = {};
  ULONG count = 0;
  if (context->GetSelection(cookie, TF_DEFAULT_SELECTION, 1, &sel, &count) != S_OK || !count) return false;
  VARIANT value;
  VariantInit(&value);
  HRESULT hr = prop->GetValue(cookie, sel.range, &value);
  sel.range->Release();
  bool allowed = false;
  if (hr == S_OK && value.vt == VT_UNKNOWN && value.punkVal) {
    com_ptr<ITfInputScope> scope;
    if (SUCCEEDED(value.punkVal->QueryInterface(IID_PPV_ARGS(&scope)))) {
      InputScope* scopes = nullptr;
      UINT size = 0;
      if (scope->GetInputScopes(&scopes, &size) == S_OK && size) {
        allowed = true;
        for (UINT idx = 0; idx < size; ++idx)
          if (scopes[idx] != IS_DEFAULT && scopes[idx] != IS_CHAT && scopes[idx] != IS_SEARCH) allowed = false;
      }
      CoTaskMemFree(scopes);
    }
  }
  VariantClear(&value);
  return allowed;
}

STDAPI WeaselTSF::DoEditSession(TfEditCookie ec) {
  // get commit string from server
  std::wstring commit;
  weasel::Config config;
  auto context = std::make_shared<weasel::Context>();
  weasel::ResponseParser parser(&commit, context.get(), &_status, &config,
                                &_cand->style());

  bool ok = m_client.GetResponseData(std::ref(parser));

  _UpdateLanguageBar(_status);

  if (ok) {
    HWND focus = GetFocus();
    if (_miroContext != _pEditSessionContext || _miroFocus != focus) _ResetMiroContext();
    if (!MiroTextScope(_pEditSessionContext, ec, focus)) _ResetMiroContext();
    else if (!_miroFocus) {
      _miroFocus = focus;
      _miroContext = _pEditSessionContext;
      m_client.FocusIn(0x4D13);
    }
    if (!commit.empty()) {
      // For auto-selecting, commit and preedit can both exist.
      // Commit and close the original composition first.
      if (!_IsComposing()) {
        _StartComposition(_pEditSessionContext,
                          _fCUASWorkaroundEnabled && !config.inline_preedit);
      }
      _InsertText(_pEditSessionContext, commit);
      _EndComposition(_pEditSessionContext, false);
      _committed = TRUE;
    } else {
      _committed = FALSE;
    }
    if (_status.composing && !_IsComposing()) {
      _StartComposition(_pEditSessionContext,
                        _fCUASWorkaroundEnabled && !config.inline_preedit);
    } else if (!_status.composing && _IsComposing()) {
      _EndComposition(_pEditSessionContext, true);
    }
    if (!_miroFocus) context->miroRevision = 0;
    _miroRevision = context->miroRevision;
    _miroPreedit = _miroRevision ? context->preedit.str : L"";
    for (auto& mark : context->miroMarks) {
      int raw = 0, start = -1, end = -1;
      for (int i=0; i<static_cast<int>(_miroPreedit.size()); ++i) {
        if (_miroPreedit[i] == L' ') continue;
        if (raw == mark.start) start = i;
        if (++raw == mark.end) { end=i+1; break; }
      }
      mark = (start >= 0 && end > start) ? weasel::TextRange(start,end,-1)
                                         : weasel::TextRange();
    }
    if (_IsComposing() && config.inline_preedit) {
      _ShowInlinePreedit(_pEditSessionContext, context);
      if (_miroRevision && !_miroTracker && context->aux.empty()) {
        context->aux.str = context->preedit.str;
        context->miroFallback = true;
      }
    } else {
      MiroUnadvise();
    }
    _UpdateCompositionWindow(_pEditSessionContext);
  }

  _UpdateUI(*context, _status);

  return TRUE;
}
