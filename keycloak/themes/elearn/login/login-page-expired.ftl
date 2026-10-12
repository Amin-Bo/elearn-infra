<#import "template.ftl" as layout>
<@layout.registrationLayout; section>
    <#if section = "header">
        ${msg("pageExpiredTitle")}
    <#elseif section = "form">
        <div class="el-stack">
            <p class="el-text">${msg("elearnPageExpiredText")}</p>
            <a class="el-btn el-btn--primary el-btn--block" id="loginContinueLink" href="${url.loginAction}">${msg("elearnContinue")}</a>
            <a class="el-btn el-btn--secondary el-btn--block" id="loginRestartLink" href="${url.loginRestartFlowUrl}">${msg("elearnRestart")}</a>
        </div>
    </#if>
</@layout.registrationLayout>
