<#import "template.ftl" as layout>
<@layout.registrationLayout displayMessage=!messagesPerField.existsError('totp','userLabel'); section>
    <#if section = "header">
        ${msg("loginTotpTitle")}
    <#elseif section = "form">
        <ol class="el-steps" id="kc-totp-settings">
            <li>
                <p>${msg("loginTotpStep1")}</p>
                <ul class="el-apps" id="kc-totp-supported-apps">
                    <#list totp.supportedApplications as app><li>${msg(app)}</li></#list>
                </ul>
            </li>
            <#if mode?? && mode = "manual">
                <li>
                    <p>${msg("loginTotpManualStep2")}</p>
                    <p><bdi dir="ltr" class="el-secret" id="kc-totp-secret-key">${totp.totpSecretEncoded}</bdi></p>
                    <p><a class="el-link" href="${totp.qrUrl}" id="mode-barcode">${msg("loginTotpScanBarcode")}</a></p>
                </li>
                <li>
                    <p>${msg("loginTotpManualStep3")}</p>
                    <ul class="el-apps">
                        <li id="kc-totp-type">${msg("loginTotpType")}${msg("elearnColon")}${msg("loginTotp." + totp.policy.type)}</li>
                        <li id="kc-totp-algorithm">${msg("loginTotpAlgorithm")}${msg("elearnColon")}<bdi dir="ltr">${totp.policy.getAlgorithmKey()}</bdi></li>
                        <li id="kc-totp-digits">${msg("loginTotpDigits")}${msg("elearnColon")}<bdi dir="ltr">${totp.policy.digits}</bdi></li>
                        <#if totp.policy.type = "totp">
                            <li id="kc-totp-period">${msg("loginTotpInterval")}${msg("elearnColon")}<bdi dir="ltr">${totp.policy.period}</bdi></li>
                        <#elseif totp.policy.type = "hotp">
                            <li id="kc-totp-counter">${msg("loginTotpCounter")}${msg("elearnColon")}<bdi dir="ltr">${totp.policy.initialCounter}</bdi></li>
                        </#if>
                    </ul>
                </li>
            <#else>
                <li>
                    <p>${msg("loginTotpStep2")}</p>
                    <img class="el-qr" id="kc-totp-secret-qr-code" src="data:image/png;base64, ${totp.totpSecretQrCode}" alt="${msg("elearnQrAlt")}" width="200" height="200">
                    <p><a class="el-link" href="${totp.manualUrl}" id="mode-manual">${msg("loginTotpUnableToScan")}</a></p>
                </li>
            </#if>
            <li><p>${msg("loginTotpStep3")}</p><p class="el-muted">${msg("loginTotpStep3DeviceName")}</p></li>
        </ol>

        <form action="${url.loginAction}" class="el-form" id="kc-totp-settings-form" method="post" data-el-once>
            <div class="el-field">
                <label for="totp" class="el-label">${msg("authenticatorCode")} <span class="el-req" aria-hidden="true">*</span></label>
                <input type="text" id="totp" name="totp" class="el-input el-input--code" dir="ltr" autocomplete="one-time-code" inputmode="numeric" aria-required="true"
                       <#if messagesPerField.existsError('totp')>aria-invalid="true" aria-describedby="input-error-totp"</#if>>
                <@layout.fieldError name="totp"/>
                <input type="hidden" id="totpSecret" name="totpSecret" value="${totp.totpSecret}">
                <#if mode??><input type="hidden" id="mode" name="mode" value="${mode}"></#if>
            </div>
            <div class="el-field">
                <label for="userLabel" class="el-label">${msg("loginTotpDeviceName")}<#if totp.otpCredentials?size gte 1> <span class="el-req" aria-hidden="true">*</span></#if></label>
                <input type="text" id="userLabel" name="userLabel" class="el-input" dir="auto" autocomplete="off"
                       <#if messagesPerField.existsError('userLabel')>aria-invalid="true" aria-describedby="input-error-userLabel"</#if>>
                <@layout.fieldError name="userLabel"/>
            </div>
            <label class="el-check">
                <input type="checkbox" id="logout-sessions" name="logout-sessions" value="on" checked>
                <span>${msg("logoutOtherSessions")}</span>
            </label>
            <div class="el-actions">
                <button type="submit" class="el-btn el-btn--primary el-btn--block el-btn--lg" id="saveTOTPBtn">${msg("doSubmit")}</button>
                <#if isAppInitiatedAction??>
                    <button type="submit" class="el-btn el-btn--secondary el-btn--block" id="cancelTOTPBtn" name="cancel-aia" value="true">${msg("doCancel")}</button>
                </#if>
            </div>
        </form>
    </#if>
</@layout.registrationLayout>
