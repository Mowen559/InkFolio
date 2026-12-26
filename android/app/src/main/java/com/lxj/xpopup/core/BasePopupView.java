package com.lxj.xpopup.core;

/** XPopup 轻量兼容桩，供海阔规则库如 hikerPop.js 直接 importClass 使用。 */
public class BasePopupView {
    public BasePopupView show() { return this; }
    public void dismiss() {}
    public boolean isShow() { return false; }
}
