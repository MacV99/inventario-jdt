import type { Tone } from "./dialogs";

const ICONS: Record<Tone, string> = {
  info: "bi-info-circle",
  success: "bi-check2-circle",
  warning: "bi-exclamation-triangle",
  danger: "bi-exclamation-octagon",
};

function region() {
  let r = document.querySelector<HTMLElement>(".toast-region");
  if (!r) {
    r = document.createElement("div");
    r.className = "toast-region";
    r.setAttribute("role", "status");
    r.setAttribute("aria-live", "polite");
    // Top layer: si no, un <dialog> abierto con showModal() tapa el aviso (z-index no alcanza)
    r.popover = "manual";
    document.body.append(r);
  }
  // Re-abrir lo pone encima del último modal abierto
  if (r.matches(":popover-open")) r.hidePopover();
  r.showPopover();
  return r;
}

function removeToast(t: HTMLElement) {
  const r = t.parentElement;
  t.remove();
  if (r && !r.childElementCount && r.matches(":popover-open")) r.hidePopover();
}

/** Aviso breve no bloqueante. Para errores que requieren lectura, usar alert(). */
export function toast(message: string, { tone = "info", timeout = 3500 }: { tone?: Tone; timeout?: number } = {}) {
  const t = document.createElement("div");
  t.className = `toast ${tone}`;
  const icon = document.createElement("i");
  icon.className = `bi ${ICONS[tone]}`;
  icon.setAttribute("aria-hidden", "true");
  const text = document.createElement("span");
  text.textContent = message;
  t.append(icon, text);
  region().append(t);
  window.setTimeout(() => {
    t.classList.add("leaving");
    t.addEventListener("transitionend", () => removeToast(t), { once: true });
    window.setTimeout(() => removeToast(t), 400);
  }, timeout);
}

const FLASH_KEY = "jdt-flash";

/** Toast que se muestra en la siguiente página (p. ej. "Ciudad creada" y luego redirigir). */
export function flash(message: string, tone: Tone = "success") {
  try {
    sessionStorage.setItem(FLASH_KEY, JSON.stringify({ message, tone }));
  } catch {
    toast(message, { tone });
  }
}

export function showFlash() {
  try {
    const raw = sessionStorage.getItem(FLASH_KEY);
    if (!raw) return;
    sessionStorage.removeItem(FLASH_KEY);
    const { message, tone } = JSON.parse(raw) as { message: string; tone: Tone };
    toast(message, { tone });
  } catch {}
}
