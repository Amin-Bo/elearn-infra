<#import "template.ftl" as layout>
<@layout.registrationLayout displayInfo=true; section>
    <#if section = "header">
        ${msg("emailVerifyTitle")}
    <#elseif section = "form">
        <div class="el-hero" aria-hidden="true">✉️</div>
        <p class="el-text">${msg("elearnVerifySent")} <bdi dir="ltr" class="el-strong">${(user.email)!''}</bdi></p>
        <p class="el-text el-muted">${msg("elearnVerifyHelp")}</p>
    <#elseif section = "info">
        <a class="el-btn el-btn--secondary el-btn--block" href="${url.loginAction}">${msg("elearnResendEmail")}</a>
    </#if>
</@layout.registrationLayout>
