<#import "template.ftl" as layout>
<#import "register-commons.ftl" as registerCommons>
<#--
  Inscription : cartes de rôle (attribut de profil « role », options lues dans son validateur « options »), puis prénom,
  nom, e-mail, nom d'utilisateur et mot de passe. Après une erreur, Keycloak ré-affiche les valeurs soumises
  (attribute.value / attribute.values). js/role-preselect.js coche la carte demandée par ?role= si aucune ne l'est.
-->
<#macro textField attribute type="text" autocomplete="" ltr=false>
    <div class="el-field">
        <label for="${attribute.name}" class="el-label">${advancedMsg(attribute.displayName!attribute.name)}<#if attribute.required> <span class="el-req" aria-hidden="true">*</span></#if></label>
        <input type="${type}" id="${attribute.name}" name="${attribute.name}" value="${(attribute.value!'')}" class="el-input"
               <#if ltr>dir="ltr"<#else>dir="auto"</#if>
               <#if autocomplete?has_content>autocomplete="${autocomplete}"</#if>
               <#if attribute.required>aria-required="true"</#if>
               <#if attribute.readOnly>disabled</#if>
               <#if attribute.annotations.inputTypeMaxlength??>maxlength="${attribute.annotations.inputTypeMaxlength}"</#if>
               <#if messagesPerField.existsError(attribute.name)>aria-invalid="true" aria-describedby="input-error-${attribute.name}"</#if>>
        <@layout.fieldError name=attribute.name/>
    </div>
</#macro>

<#macro roleCards attribute>
    <#if attribute.validators.options?? && attribute.validators.options.options??>
        <#assign roleOptions = attribute.validators.options.options>
    <#else>
        <#assign roleOptions = []>
    </#if>
    <fieldset class="el-roles" <#if messagesPerField.existsError('role')>aria-describedby="input-error-role"</#if>>
        <legend class="el-label">${msg("elearnRoleLegend")} <span class="el-req" aria-hidden="true">*</span></legend>
        <div class="el-roles__list">
            <#list roleOptions as option>
                <div class="el-role">
                    <input type="radio" class="el-role__input" id="role-${option}" name="role" value="${option}"
                           <#if attribute.values?seq_contains(option)>checked</#if>
                           <#if messagesPerField.existsError('role')>aria-invalid="true"</#if>
                           <#assign describedBy = (messagesPerField.existsError('role')?then('input-error-role', '') + (option == 'STUDENT')?then(' role-student-note', ''))?trim>
                           <#if describedBy?has_content>aria-describedby="${describedBy}"</#if>>
                    <label class="el-role__card el-role__card--${option?lower_case}" for="role-${option}">
                        <span class="el-role__icon" aria-hidden="true">
                            <#if option == 'TEACHER'>
                                <svg viewBox="0 0 24 24" width="26" height="26" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M2 3h20"/><path d="M21 3v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V3"/><path d="m7 21 5-5 5 5"/></svg>
                            <#elseif option == 'STUDENT'>
                                <svg viewBox="0 0 24 24" width="26" height="26" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 10a4 4 0 0 1 4-4h8a4 4 0 0 1 4 4v10a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2z"/><path d="M8 10h8"/><path d="M8 18h8"/><path d="M8 22v-6a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v6"/><path d="M9 6V4a2 2 0 0 1 2-2h2a2 2 0 0 1 2 2v2"/></svg>
                            <#else>
                                <svg viewBox="0 0 24 24" width="26" height="26" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/></svg>
                            </#if>
                        </span>
                        <span class="el-role__text">
                            <span class="el-role__title">${msg("elearnRole." + option)}</span>
                            <span class="el-role__desc">${msg("elearnRole." + option + ".desc")}</span>
                        </span>
                    </label>
                    <#if option == 'STUDENT'>
                        <p class="el-role__note" id="role-student-note">${msg("elearnStudentUnder15")}</p>
                    </#if>
                </div>
            </#list>
        </div>
        <#if messagesPerField.existsError('role')>
            <p class="el-error" id="input-error-role" aria-live="polite">${msg("elearnRoleRequired")}</p>
        </#if>
    </fieldset>
</#macro>

<@layout.registrationLayout displayMessage=messagesPerField.exists('global') displayRequiredFields=true displayInfo=true; section>
    <#if section = "header">
        <#if messageHeader??>${kcSanitize(msg("${messageHeader}"))?no_esc}<#else>${msg("elearnRegisterTitle")}</#if>
    <#elseif section = "form">
        <#assign attrs = {}>
        <#list profile.attributes as a><#assign attrs = attrs + {a.name: a}></#list>

        <form id="kc-register-form" class="el-form" action="${url.registrationAction}" method="post" data-el-once>
            <#if attrs.role??><@roleCards attribute=attrs.role/></#if>

            <div class="el-row">
                <#if attrs.firstName??><@textField attribute=attrs.firstName autocomplete="given-name"/></#if>
                <#if attrs.lastName??><@textField attribute=attrs.lastName autocomplete="family-name"/></#if>
            </div>
            <#if attrs.email??><@textField attribute=attrs.email type="email" autocomplete="email" ltr=true/></#if>
            <#if attrs.username??><@textField attribute=attrs.username autocomplete="username" ltr=true/></#if>

            <#-- Attributs ajoutés plus tard au profil : rendus en champ texte simple. -->
            <#list profile.attributes as a>
                <#if !['role','firstName','lastName','email','username']?seq_contains(a.name)>
                    <@textField attribute=a/>
                </#if>
            </#list>

            <#if passwordRequired??>
                <div class="el-field">
                    <label for="password" class="el-label">${msg("password")} <span class="el-req" aria-hidden="true">*</span></label>
                    <div class="el-input-group" dir="ltr">
                        <input type="password" id="password" class="el-input" name="password" autocomplete="new-password" aria-required="true"
                               aria-describedby="password-hint<#if messagesPerField.existsError('password')> input-error-password</#if>"
                               <#if messagesPerField.existsError('password','password-confirm')>aria-invalid="true"</#if>>
                        <@layout.revealButton target="password"/>
                    </div>
                    <p class="el-hint" id="password-hint">
                        <#if (passwordPolicies.length)??>${msg("elearnPasswordHint", passwordPolicies.length)}<#else>${msg("elearnPasswordHintDefault")}</#if>
                    </p>
                    <@layout.fieldError name="password"/>
                </div>
                <div class="el-field">
                    <label for="password-confirm" class="el-label">${msg("passwordConfirm")} <span class="el-req" aria-hidden="true">*</span></label>
                    <div class="el-input-group" dir="ltr">
                        <input type="password" id="password-confirm" class="el-input" name="password-confirm" autocomplete="new-password" aria-required="true"
                               <#if messagesPerField.existsError('password-confirm')>aria-invalid="true" aria-describedby="input-error-password-confirm"</#if>>
                        <@layout.revealButton target="password-confirm" confirm=true/>
                    </div>
                    <@layout.fieldError name="password-confirm"/>
                </div>
            </#if>

            <@registerCommons.termsAcceptance/>

            <button class="el-btn el-btn--primary el-btn--block el-btn--lg" type="submit">${msg("elearnRegisterSubmit")}</button>
        </form>
        <script type="module" src="${url.resourcesPath}/js/role-preselect.js"></script>
    <#elseif section = "info">
        <p>${msg("elearnHaveAccount")} <a class="el-link" href="${url.loginUrl}">${msg("doLogIn")}</a></p>
    </#if>
</@layout.registrationLayout>
