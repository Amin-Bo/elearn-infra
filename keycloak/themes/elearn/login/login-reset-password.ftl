<#import "template.ftl" as layout>
<@layout.registrationLayout displayInfo=true displayMessage=!messagesPerField.existsError('username'); section>
    <#if section = "header">
        ${msg("emailForgotTitle")}
    <#elseif section = "form">
        <form id="kc-reset-password-form" class="el-form" action="${url.loginAction}" method="post" data-el-once>
            <div class="el-field">
                <label for="username" class="el-label"><#if !realm.loginWithEmailAllowed>${msg("username")}<#elseif !realm.registrationEmailAsUsername>${msg("usernameOrEmail")}<#else>${msg("email")}</#if></label>
                <input type="text" id="username" name="username" class="el-input" dir="ltr" autofocus autocomplete="username" autocapitalize="none" spellcheck="false"
                       value="${(auth.attemptedUsername!'')}"
                       aria-describedby="reset-hint<#if messagesPerField.existsError('username')> input-error-username</#if>"
                       <#if messagesPerField.existsError('username')>aria-invalid="true"</#if>>
                <p class="el-hint" id="reset-hint"><#if realm.duplicateEmailsAllowed>${msg("emailInstructionUsername")}<#else>${msg("emailInstruction")}</#if></p>
                <@layout.fieldError name="username"/>
            </div>
            <button class="el-btn el-btn--primary el-btn--block el-btn--lg" type="submit">${msg("elearnSendLink")}</button>
        </form>
    <#elseif section = "info">
        <a class="el-link" href="${url.loginUrl}">${msg("elearnBackToLogin")}</a>
    </#if>
</@layout.registrationLayout>
