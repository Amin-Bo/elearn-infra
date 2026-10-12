// Pré-sélection du rôle sur la page d'inscription : l'application ajoute ?role=TEACHER|STUDENT|PARENT à l'URL
// d'autorisation. On coche la carte correspondante seulement si aucune ne l'est déjà (après une erreur de formulaire,
// Keycloak ré-affiche la valeur soumise) ; une valeur inconnue est ignorée. La valeur est gardée pour l'onglet
// (sessionStorage) le temps d'un changement de langue.
const KEY = "elearn.kcRole";
const ROLES = ["TEACHER", "STUDENT", "PARENT"];

// Le rôle mémorisé survit aux changements de langue (kc_locale) ; il est effacé quand l'URL n'a pas de ?role
// (page de connexion → « Créer un compte »), pour qu'une ancienne pré-sélection ne revienne pas.
function wanted() {
  const fromUrl = new URLSearchParams(location.search).get("role");
  const valid = fromUrl && ROLES.includes(fromUrl) ? fromUrl : null;
  try {
    if (valid) {
      sessionStorage.setItem(KEY, valid);
      return valid;
    }
    const saved = sessionStorage.getItem(KEY);
    // pas de ?role dans l'URL : la valeur mémorisée ne sert que pour un changement de langue (kc_locale dans l'URL) et
    // reste donc en place pour les changements suivants ; toute autre arrivée (lien « Créer un compte » de la
    // connexion…) l'efface et repart de zéro.
    if (saved && new URLSearchParams(location.search).has("kc_locale")) {
      return ROLES.includes(saved) ? saved : null;
    }
    sessionStorage.removeItem(KEY);
    return null;
  } catch {
    return valid;
  }
}

const role = wanted();
const radios = Array.from(document.querySelectorAll('input[type=radio][name="role"]'));
if (role && ROLES.includes(role) && !radios.some((r) => r.checked)) {
  const target = radios.find((r) => r.value === role);
  if (target) target.checked = true;
}
