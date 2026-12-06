// The cosmic layout's notifications ("toast": "cosmic-toast" in it): Herdr's own (an agent finished, needs you)
// and every notify(). Each goes to the cosmic mod, which shows it in place of the line under its input box, so
// this copy hands it on and closes at once.

import { View, div } from "gpui-kit";
import { props, closeOverlay, setShared } from "herdr";

export default class CosmicToast extends View {
  init(_props, _cx) {
    const p = props() ?? {};
    if (!p.overlay) return; // `herdr-app check` makes a copy with no notification
    setShared("cosmic.toast", { title: p.title ?? "", body: p.body ?? "", level: p.level ?? "info",
      icon: p.icon ?? null, action: p.action ?? null, timeout: p.timeout ?? null, at: Date.now() });
    closeOverlay(p.overlay);
  }

  render(_cx) {
    return div();
  }
}
