<#import "template.ftl" as layout>
<@layout.registrationLayout displayMessage=false; section>
    <#if section = "header">
        ${msg("elearnErrorTitle")}
    <#elseif section = "form">
        <div id="kc-error-message" class="el-stack">
            <p class="el-text" role="alert">${kcSanitize(message.summary)?no_esc}</p>
            <#if !skipLink?? && client?? && client.baseUrl?has_content>
                <a class="el-btn el-btn--primary el-btn--block" id="backToApplication" href="${client.baseUrl}">${msg("elearnBackToApp")}</a>
            </#if>
        </div>
    </#if>
</@layout.registrationLayout>
