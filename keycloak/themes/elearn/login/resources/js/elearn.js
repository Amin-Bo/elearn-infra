// Comportements communs du thème eLearn (module chargé par template.ftl ; aucun script en ligne, aucune dépendance).
import { startSessionPolling } from "./authChecker.js";

// Connexion faite dans un autre onglet : Keycloak redirige cet onglet (même comportement que le thème de base).
const polling = document.body.dataset.ssoPolling;
if (polling) startSessionPolling(polling);

// Bouton « Afficher / Masquer » des mots de passe : le libellé change, le champ passe de password à text.
document.querySelectorAll("[data-el-reveal]").forEach((button) => {
  const field = document.getElementById(button.getAttribute("aria-controls"));
  if (!field) return;
  button.addEventListener("click", () => {
    const show = field.type === "password";
    field.type = show ? "text" : "password";
    button.textContent = show ? button.dataset.labelHide : button.dataset.labelShow;
    button.setAttribute("aria-label", show ? button.dataset.ariaHide : button.dataset.ariaShow);
    button.setAttribute("aria-pressed", String(show));
  });
});

// Un seul envoi par formulaire (double clic, réseau lent).
document.querySelectorAll("form[data-el-once]").forEach((form) => {
  form.addEventListener("submit", () => {
    form.querySelectorAll("button[type=submit]:not([name=cancel-aia])").forEach((b) => {
      // désactivé après l'envoi : la valeur du bouton cliqué (ex. name="login") part quand même
      setTimeout(() => b.setAttribute("disabled", ""), 0);
    });
  });
});
