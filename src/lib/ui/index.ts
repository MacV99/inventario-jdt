// Punto de entrada del runtime de UI. Se importa una vez en AppLayout.
// Registra los custom elements y expone `window.ui` para islas React y scripts sueltos.
import { DsSelect } from "./select";
import { DsMenu } from "./menu";
import { DsDate } from "./date";
import { alert, confirm, openModal, closeModal } from "./dialogs";
import { toast, flash, showFlash } from "./toast";
import { initTabs } from "./tabs";
import { initPasswordToggles } from "./password";
import { initTooltips } from "./tooltip";
import { initTableSort } from "./table-sort";
import { initTableCards } from "./table-cards";
import { initTableHeads } from "./table-head";
import { initDragScroll } from "./drag-scroll";
import { initNumericInputs } from "./numeric";
import { busy, initProgress } from "./busy";

if (!customElements.get("ds-select")) customElements.define("ds-select", DsSelect);
if (!customElements.get("ds-menu")) customElements.define("ds-menu", DsMenu);
if (!customElements.get("ds-date")) customElements.define("ds-date", DsDate);
initPasswordToggles();
initTooltips();
initTableSort();
initTableCards();
initTableHeads();
initDragScroll();
initProgress();
initTabs();
initNumericInputs();

// Abrir/cerrar modales declarativamente: <button data-modal-open="id"> / <button data-modal-close>
document.addEventListener("click", (e) => {
  const target = e.target as HTMLElement;
  const opener = target.closest<HTMLElement>("[data-modal-open]");
  if (opener) openModal(opener.dataset.modalOpen!);
  const closer = target.closest<HTMLElement>("[data-modal-close]");
  if (closer) closer.closest("dialog")?.close();
});

export const ui = { alert, confirm, toast, flash, openModal, closeModal, busy };

declare global {
  interface Window {
    ui: typeof ui;
  }
}

window.ui = ui;
showFlash();
