<#import "template.ftl" as layout>
<@layout.registrationLayout displayMessage=false; section>
    <#if section = "header">
        <#if messageHeader??>${kcSanitize(msg("${messageHeader}"))?no_esc}<#else>${message.summary}</#if>
    <#elseif section = "form">
        <div id="kc-info-message" class="el-stack">
            <p class="el-text">${message.summary}<#if requiredActions??><#list requiredActions>${msg("elearnColon")}<strong><#items as reqActionItem>${kcSanitize(msg("requiredAction.${reqActionItem}"))?no_esc}<#sep>, </#items></strong></#list></#if></p>
            <#if !skipLink??>
                <#if pageRedirectUri?has_content>
                    <a class="el-btn el-btn--primary el-btn--block" href="${pageRedirectUri}">${msg("elearnBackToApp")}</a>
                <#elseif actionUri?has_content>
                    <a class="el-btn el-btn--primary el-btn--block" href="${actionUri}">${msg("elearnContinue")}</a>
                <#elseif (client.baseUrl)?has_content>
                    <a class="el-btn el-btn--primary el-btn--block" href="${client.baseUrl}">${msg("elearnBackToApp")}</a>
                </#if>
            </#if>
        </div>
    </#if>
</@layout.registrationLayout>
