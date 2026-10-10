<#import "template.ftl" as layout>
<@layout.registrationLayout displayMessage=!messagesPerField.existsError('totp'); section>
    <#if section = "header">
        ${msg("elearnOtpTitle")}
    <#elseif section = "form">
        <form id="kc-otp-login-form" class="el-form" action="${url.loginAction}" method="post" data-el-once>
            <#if otpLogin.userOtpCredentials?size gt 1>
                <fieldset class="el-field">
                    <legend class="el-label">${msg("elearnOtpDevice")}</legend>
                    <#list otpLogin.userOtpCredentials as otpCredential>
                        <label class="el-check">
                            <input id="kc-otp-credential-${otpCredential?index}" type="radio" name="selectedCredentialId" value="${otpCredential.id}"
                                   <#if otpCredential.id == otpLogin.selectedCredentialId>checked</#if>>
                            <span dir="auto">${otpCredential.userLabel}</span>
                        </label>
                    </#list>
                </fieldset>
            </#if>
            <div class="el-field">
                <label for="otp" class="el-label">${msg("loginOtpOneTime")}</label>
                <input id="otp" name="otp" type="text" class="el-input el-input--code" dir="ltr" autofocus
                       autocomplete="one-time-code" inputmode="numeric"
                       <#if messagesPerField.existsError('totp')>aria-invalid="true" aria-describedby="input-error-totp"</#if>>
                <@layout.fieldError name="totp"/>
            </div>
            <button class="el-btn el-btn--primary el-btn--block el-btn--lg" name="login" id="kc-login" type="submit">${msg("doLogIn")}</button>
        </form>
    </#if>
</@layout.registrationLayout>
