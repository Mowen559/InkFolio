package com.lxj.xpopup.interfaces;

import com.lxj.xpopup.core.BasePopupView;

/** XPopup 回调接口轻量兼容桩。 */
public interface XPopupCallback {
    void onCreated(BasePopupView popupView);
    void beforeShow(BasePopupView popupView);
    void onShow(BasePopupView popupView);
    void onDismiss(BasePopupView popupView);
    void beforeDismiss(BasePopupView popupView);
    boolean onBackPressed(BasePopupView popupView);
    void onKeyBoardStateChanged(BasePopupView popupView, int height);
    void onDrag(BasePopupView popupView, int value, float percent, boolean upOrLeft);
}
