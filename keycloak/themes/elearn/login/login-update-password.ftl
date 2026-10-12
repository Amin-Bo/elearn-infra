<#import "template.ftl" as layout>
<@layout.registrationLayout displayMessage=!messagesPerField.existsError('password','password-confirm'); section>
    <#if section = "header">
        ${msg("elearnNewPasswordTitle")}
    <#elseif section = "form">
        <form id="kc-passwd-update-form" class="el-form" action="${url.loginAction}" method="post" data-el-once>
            <div class="el-field">
                <label for="password-new" class="el-label">${msg("passwordNew")}</label>
                <div class="el-input-group" dir="ltr">
                    <input type="password" id="password-new" name="password-new" class="el-input" autofocus autocomplete="new-password"
                           aria-describedby="password-hint<#if messagesPerField.existsError('password')> input-error-password</#if>"
                           <#if messagesPerField.existsError('password','password-confirm')>aria-invalid="true"</#if>>
                    <@layout.revealButton target="password-new"/>
                </div>
                <p class="el-hint" id="password-hint">
                    <#if (passwordPolicies.length)??>${msg("elearnPasswordHint", passwordPolicies.length)}<#else>${msg("elearnPasswordHintDefault")}</#if>
                </p>
                <@layout.fieldError name="password"/>
            </div>
            <div class="el-field">
                <label for="password-confirm" class="el-label">${msg("passwordConfirm")}</label>
                <div class="el-input-group" dir="ltr">
                    <input type="password" id="password-confirm" name="password-confirm" class="el-input" autocomplete="new-password"
                           <#if messagesPerField.existsError('password-confirm')>aria-invalid="true" aria-describedby="input-error-password-confirm"</#if>>
                    <@layout.revealButton target="password-confirm" confirm=true/>
                </div>
                <@layout.fieldError name="password-confirm"/>
            </div>
            <label class="el-check">
                <input type="checkbox" id="logout-sessions" name="logout-sessions" value="on" checked>
                <span>${msg("logoutOtherSessions")}</span>
            </label>
            <div class="el-actions">
                <button class="el-btn el-btn--primary el-btn--block el-btn--lg" type="submit">${msg("doSubmit")}</button>
                <#if isAppInitiatedAction??>
                    <button class="el-btn el-btn--secondary el-btn--block" type="submit" name="cancel-aia" value="true">${msg("doCancel")}</button>
                </#if>
            </div>
        </form>
    </#if>
</@layout.registrationLayout>
