package com.lxj.xpopup;

import com.lxj.xpopup.core.BasePopupView;
import com.lxj.xpopup.interfaces.XPopupCallback;

/** XPopup Builder 轻量兼容桩。 */
public class XPopup {
    public static class Builder {
        public Builder(Object context) {}
        public Builder asCustom(BasePopupView view) { return this; }
        public Builder setPopupCallback(XPopupCallback callback) { return this; }
        public Builder popupAnimation(Object anim) { return this; }
        public Builder moveUpToKeyboard(boolean move) { return this; }
        public Builder dismissOnBackPressed(boolean dismiss) { return this; }
        public Builder dismissOnTouchOutside(boolean dismiss) { return this; }
        public Builder hasShadowBg(boolean hasShadow) { return this; }
        public Builder autoDismiss(boolean auto) { return this; }
        public BasePopupView show() { return new BasePopupView(); }
    }
}
