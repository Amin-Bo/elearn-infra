// Pré-sélection du rôle sur la page d'inscription : l'application ajoute ?role=TEACHER|STUDENT|PARENT à l'URL
// d'autorisation. On coche la carte correspondante seulement si aucune ne l'est déjà (après une erreur de formulaire,
// Keycloak ré-affiche la valeur soumise) ; une valeur inconnue est ignorée. La valeur est gardée pour l'onglet
// (sessionStorage) : changer de langue avant de choisir ne la perd pas.
const KEY = "elearn.kcRole";
const ROLES = ["TEACHER", "STUDENT", "PARENT"];

function wanted() {
  const fromUrl = new URLSearchParams(location.search).get("role");
  try {
    if (fromUrl && ROLES.includes(fromUrl)) sessionStorage.setItem(KEY, fromUrl);
    return fromUrl && ROLES.includes(fromUrl) ? fromUrl : sessionStorage.getItem(KEY);
  } catch {
    return fromUrl;
  }
}

const role = wanted();
const radios = Array.from(document.querySelectorAll('input[type=radio][name="role"]'));
if (role && ROLES.includes(role) && !radios.some((r) => r.checked)) {
  const target = radios.find((r) => r.value === role);
  if (target) target.checked = true;
}
