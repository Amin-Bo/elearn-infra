<#import "template.ftl" as layout>
<@layout.registrationLayout displayMessage=!messagesPerField.existsError('username','password') displayInfo=realm.password && realm.registrationAllowed && !registrationDisabled??; section>
    <#if section = "header">
        ${msg("elearnLoginTitle")}
    <#elseif section = "form">
        <#if realm.password>
            <#assign loginError = messagesPerField.existsError('username','password')>
            <form id="kc-form-login" class="el-form" action="${url.loginAction}" method="post" data-el-once>
                <#if !usernameHidden??>
                    <div class="el-field">
                        <label for="username" class="el-label"><#if !realm.loginWithEmailAllowed>${msg("username")}<#elseif !realm.registrationEmailAsUsername>${msg("usernameOrEmail")}<#else>${msg("email")}</#if></label>
                        <input id="username" class="el-input" name="username" value="${(login.username!'')}" type="text" dir="ltr"
                               autofocus autocomplete="username" autocapitalize="none" spellcheck="false"
                               <#if loginError>aria-invalid="true" aria-describedby="input-error-username"</#if>>
                        <#if loginError>
                            <p class="el-error" id="input-error-username" aria-live="polite">${kcSanitize(messagesPerField.getFirstError('username','password'))?no_esc}</p>
                        </#if>
                    </div>
                </#if>

                <div class="el-field">
                    <label for="password" class="el-label">${msg("password")}</label>
                    <div class="el-input-group" dir="ltr">
                        <input id="password" class="el-input" name="password" type="password" autocomplete="current-password"
                               <#if loginError>aria-invalid="true" aria-describedby="input-error-username"</#if>>
                        <@layout.revealButton target="password"/>
                    </div>
                    <#if usernameHidden?? && loginError>
                        <p class="el-error" id="input-error-username" aria-live="polite">${kcSanitize(messagesPerField.getFirstError('username','password'))?no_esc}</p>
                    </#if>
                </div>

                <div class="el-options">
                    <#if realm.rememberMe && !usernameHidden??>
                        <label class="el-check">
                            <input id="rememberMe" name="rememberMe" type="checkbox" <#if login.rememberMe??>checked</#if>>
                            <span>${msg("rememberMe")}</span>
                        </label>
                    </#if>
                    <#if realm.resetPasswordAllowed>
                        <a class="el-link" href="${url.loginResetCredentialsUrl}">${msg("doForgotPassword")}</a>
                    </#if>
                </div>

                <input type="hidden" id="id-hidden-input" name="credentialId" <#if auth.selectedCredential?has_content>value="${auth.selectedCredential}"</#if>>
                <button class="el-btn el-btn--primary el-btn--block el-btn--lg" name="login" id="kc-login" type="submit">${msg("doLogIn")}</button>
            </form>
        </#if>
    <#elseif section = "info">
        <#if realm.password && realm.registrationAllowed && !registrationDisabled??>
            <p id="kc-registration">${msg("noAccount")} <a class="el-link" href="${url.registrationUrl}">${msg("elearnCreateAccount")}</a></p>
        </#if>
    </#if>
</@layout.registrationLayout>
