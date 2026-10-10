<#--
  Mise en page commune du thème eLearn. Même macro et mêmes sections que le template.ftl de « base »
  (header, show-username, form, info, socialProviders) : les gabarits de « base » non redéfinis s'y affichent aussi.
  Aucune valeur saisie par l'utilisateur n'est rendue avec ?no_esc ; seuls les messages Keycloak passent par kcSanitize.
-->
<#macro registrationLayout bodyClass="" displayInfo=false displayMessage=true displayRequiredFields=false>
<!DOCTYPE html>
<html lang="${(locale.currentLanguageTag)!'fr'}" dir="${((locale.rtl)!false)?then('rtl','ltr')}">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="robots" content="noindex, nofollow">
    <meta name="color-scheme" content="light">
    <meta name="theme-color" content="#F4F2EE">
    <title>${msg("loginTitle",(realm.displayName!'eLearn'))}</title>
    <link rel="icon" type="image/svg+xml" href="${url.resourcesPath}/img/favicon.svg">
    <#if properties.styles?has_content>
        <#list properties.styles?split(' ') as style>
            <link href="${url.resourcesPath}/${style}" rel="stylesheet">
        </#list>
    </#if>
    <script type="module" src="${url.resourcesPath}/js/elearn.js"></script>
</head>
<body class="el-body ${bodyClass}" data-sso-polling="${url.ssoLoginInOtherTabsUrl}">
<div class="el-page">
    <header class="el-top">
        <span class="el-logo" dir="ltr"><span class="el-logo__dot" aria-hidden="true"></span>eLearn</span>
        <#if realm.internationalizationEnabled && locale.supported?size gt 1>
            <nav class="el-lang" aria-label="${msg("languages")}">
                <#list locale.supported as l>
                    <a class="el-lang__link" href="${l.url}" lang="${l.languageTag}" hreflang="${l.languageTag}"
                       <#if l.languageTag == locale.currentLanguageTag>aria-current="true"</#if>>${l.label}</a>
                </#list>
            </nav>
        </#if>
    </header>

    <main class="el-card" id="kc-content">
        <#if !(auth?has_content && auth.showUsername() && !auth.showResetCredentials())>
            <h1 class="el-title" id="kc-page-title"><#nested "header"></h1>
        <#else>
            <#nested "show-username">
            <h1 class="el-title" id="kc-page-title"><#nested "header"></h1>
            <div class="el-attempted" id="kc-username">
                <bdi dir="ltr" id="kc-attempted-username">${auth.attemptedUsername}</bdi>
                <a class="el-link" id="reset-login" href="${url.loginRestartFlowUrl}">${msg("elearnChangeAccount")}</a>
            </div>
        </#if>

        <#if displayRequiredFields>
            <p class="el-required-note">${msg("elearnRequiredNote")}</p>
        </#if>

        <#-- Les avertissements de connexion ne concernent pas les actions lancées par l'application. -->
        <#if displayMessage && message?has_content && (message.type != 'warning' || !isAppInitiatedAction??)>
            <div class="el-alert el-alert--${message.type}" <#if message.type == 'error'>role="alert"<#else>role="status"</#if>>
                <span class="el-alert__text">${kcSanitize(message.summary)?no_esc}</span>
            </div>
        </#if>

        <#nested "form">

        <#if auth?has_content && auth.showTryAnotherWayLink()>
            <form id="kc-select-try-another-way-form" action="${url.loginAction}" method="post" class="el-options">
                <input type="hidden" name="tryAnotherWay" value="on">
                <button type="submit" class="el-link-button" id="try-another-way">${msg("doTryAnotherWay")}</button>
            </form>
        </#if>

        <#nested "socialProviders">

        <#if displayInfo>
            <div class="el-info" id="kc-info">
                <#nested "info">
            </div>
        </#if>
    </main>

    <footer class="el-footer">${msg("elearnFooter")}</footer>
</div>
</body>
</html>
</#macro>

<#-- Message d'erreur d'un champ (texte Keycloak assaini), relié au champ par aria-describedby="input-error-<nom>". -->
<#macro fieldError name>
    <#if messagesPerField.existsError(name)>
        <p class="el-error" id="input-error-${name}" aria-live="polite">${kcSanitize(messagesPerField.get(name))?no_esc}</p>
    </#if>
</#macro>

<#-- Bouton « Afficher / Masquer » d'un champ mot de passe (js/elearn.js). -->
<#macro revealButton target confirm=false>
    <#assign showKey = confirm?then('elearnShowConfirm', 'showPassword')>
    <#assign hideKey = confirm?then('elearnHideConfirm', 'hidePassword')>
    <button type="button" class="el-reveal" aria-controls="${target}" aria-pressed="false" aria-label="${msg(showKey)}" data-el-reveal
            data-label-show="${msg('elearnShow')}" data-label-hide="${msg('elearnHide')}"
            data-aria-show="${msg(showKey)}" data-aria-hide="${msg(hideKey)}">${msg('elearnShow')}</button>
</#macro>
