import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/branding/brand.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/providers/auth_service_provider.dart';
import '../../../shared/services/auth_service.dart';
import '../domain/auth_validators.dart';

/// Cadre commun des écrans d'authentification.
class _AuthScaffold extends StatelessWidget {
  const _AuthScaffold({
    required this.title,
    required this.children,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: AppCard(
                padding: EdgeInsets.all(
                  MediaQuery.sizeOf(context).width < 400
                      ? AppSpacing.lg
                      : AppSpacing.xl,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.md,
                  children: [
                    const Center(
                      child: BrandLogo(
                        key: ValueKey('brand-logo'),
                        kind: BrandLogoKind.vertical,
                        height: 104,
                      ),
                    ),
                    Text(
                      Brand.tagline,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                        letterSpacing: 0.3,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    if (subtitle != null)
                      Text(subtitle!, textAlign: TextAlign.center),
                    ...children,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PasswordField extends StatefulWidget {
  const _PasswordField({
    required this.label,
    required this.controller,
    required this.validator,
    this.fieldKey,
    this.onSubmitted,
  });

  final String label;
  final TextEditingController controller;
  final FormFieldValidator<String> validator;
  final Key? fieldKey;
  final VoidCallback? onSubmitted;

  @override
  State<_PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<_PasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      key: widget.fieldKey,
      controller: widget.controller,
      obscureText: _hidden,
      validator: widget.validator,
      onFieldSubmitted: (_) => widget.onSubmitted?.call(),
      decoration: InputDecoration(
        labelText: '${widget.label} *',
        suffixIcon: IconButton(
          tooltip: _hidden ? 'Afficher' : 'Masquer',
          icon: Icon(
            _hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          ),
          onPressed: () => setState(() => _hidden = !_hidden),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.isError = true});

  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final color = isError ? AppColors.danger : AppColors.success;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: isError ? AppColors.dangerSoft : AppColors.successSoft,
          borderRadius: BorderRadius.circular(AppSpacing.radius),
        ),
        child: Text(text, style: TextStyle(color: color)),
      ),
    );
  }
}

mixin _Submitting<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool loading = false;
  String? error;

  AuthActions? get auth => ref.read(authServiceProvider);

  Future<void> run(Future<void> Function(AuthActions auth) action) async {
    final actions = auth;
    if (actions == null) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      await action(actions);
    } catch (failure) {
      if (mounted) setState(() => error = '$failure');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }
}

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> with _Submitting {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    await run(
      (auth) => auth.signIn(email: _email.text, password: _password.text),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _AuthScaffold(
      title: 'Connexion',
      subtitle: 'Connectez-vous pour accéder à votre boutique.',
      children: [
        Form(
          key: _formKey,
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppSpacing.md,
              children: [
                AppTextField(
                  key: const ValueKey('login-email'),
                  label: 'Adresse e-mail',
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  validator: AuthValidators.email,
                ),
                _PasswordField(
                  fieldKey: const ValueKey('login-password'),
                  label: 'Mot de passe',
                  controller: _password,
                  validator: (v) => (v == null || v.isEmpty)
                      ? 'Ce champ est obligatoire.'
                      : null,
                  onSubmitted: _submit,
                ),
              ],
            ),
          ),
        ),
        if (error != null) _Message(error!),
        AppButton(
          key: const ValueKey('login-submit'),
          label: 'Se connecter',
          icon: Icons.login,
          isLoading: loading,
          onPressed: _submit,
          expand: true,
        ),
        AppButton(
          label: 'Mot de passe oublié ?',
          variant: AppButtonVariant.text,
          onPressed: () => context.go('/mot-de-passe-oublie'),
        ),
        const Divider(),
        AppButton(
          key: const ValueKey('go-signup'),
          label: 'Créer un compte',
          icon: Icons.person_add_alt,
          variant: AppButtonVariant.secondary,
          onPressed: () => context.go('/inscription'),
          expand: true,
        ),
      ],
    );
  }
}

class SignUpPage extends ConsumerStatefulWidget {
  const SignUpPage({super.key});

  @override
  ConsumerState<SignUpPage> createState() => _SignUpPageState();
}

class _SignUpPageState extends ConsumerState<SignUpPage> with _Submitting {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  bool _awaitingConfirmation = false;

  @override
  void dispose() {
    for (final c in [_name, _email, _password, _confirmation]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    await run((auth) async {
      final outcome = await auth.signUp(
        fullName: _name.text,
        email: _email.text,
        password: _password.text,
      );
      // Connecté : la redirection de session ouvre l'accueil. Sinon, on
      // n'annonce jamais une connexion qui n'a pas eu lieu.
      if (outcome == SignUpOutcome.confirmationRequired && mounted) {
        setState(() => _awaitingConfirmation = true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_awaitingConfirmation) {
      return _AuthScaffold(
        title: 'Confirmez votre adresse e-mail',
        children: [
          _Message(
            'Compte créé. Un e-mail de confirmation a été envoyé à '
            '${_email.text.trim()}. Ouvrez le lien depuis cette tablette, puis '
            'connectez-vous. Vous n’êtes pas encore connecté.',
            isError: false,
          ),
          AppButton(
            label: 'Aller à la connexion',
            onPressed: () => context.go('/connexion'),
            expand: true,
          ),
        ],
      );
    }
    return _AuthScaffold(
      title: 'Créer un compte',
      subtitle: 'Un seul compte suffit pour gérer votre boutique.',
      children: [
        Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.md,
            children: [
              AppTextField(
                key: const ValueKey('signup-name'),
                label: 'Nom complet',
                controller: _name,
                validator: AuthValidators.fullName,
              ),
              AppTextField(
                key: const ValueKey('signup-email'),
                label: 'Adresse e-mail',
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                validator: AuthValidators.email,
              ),
              _PasswordField(
                fieldKey: const ValueKey('signup-password'),
                label: 'Mot de passe',
                controller: _password,
                validator: AuthValidators.password,
              ),
              _PasswordField(
                fieldKey: const ValueKey('signup-confirmation'),
                label: 'Confirmation du mot de passe',
                controller: _confirmation,
                validator: (v) =>
                    AuthValidators.confirmation(v, _password.text),
                onSubmitted: _submit,
              ),
              const Text(
                'Au moins 8 caractères, avec une lettre et un chiffre.',
                style: TextStyle(color: AppColors.textMuted),
              ),
            ],
          ),
        ),
        if (error != null) _Message(error!),
        AppButton(
          key: const ValueKey('signup-submit'),
          label: 'Créer le compte',
          icon: Icons.check,
          isLoading: loading,
          onPressed: _submit,
          expand: true,
        ),
        AppButton(
          label: 'J’ai déjà un compte',
          variant: AppButtonVariant.text,
          onPressed: () => context.go('/connexion'),
        ),
      ],
    );
  }
}

class ForgotPasswordPage extends ConsumerStatefulWidget {
  const ForgotPasswordPage({super.key});

  @override
  ConsumerState<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends ConsumerState<ForgotPasswordPage>
    with _Submitting {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  bool _sent = false;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    await run((auth) async {
      await auth.requestPasswordReset(_email.text);
      if (mounted) setState(() => _sent = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return _AuthScaffold(
      title: 'Mot de passe oublié',
      subtitle: 'Recevez un lien pour choisir un nouveau mot de passe.',
      children: [
        if (_sent)
          const _Message(
            'Si un compte existe pour cette adresse, un e-mail vient d’être '
            'envoyé. Ouvrez le lien depuis cette tablette.',
            isError: false,
          )
        else ...[
          Form(
            key: _formKey,
            child: AppTextField(
              key: const ValueKey('reset-email'),
              label: 'Adresse e-mail',
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              validator: AuthValidators.email,
            ),
          ),
          if (error != null) _Message(error!),
          AppButton(
            key: const ValueKey('reset-submit'),
            label: 'Envoyer le lien',
            icon: Icons.mail_outline,
            isLoading: loading,
            onPressed: _submit,
            expand: true,
          ),
        ],
        AppButton(
          label: 'Retour à la connexion',
          variant: AppButtonVariant.text,
          onPressed: () => context.go('/connexion'),
        ),
      ],
    );
  }
}

/// Ouvert par le lien de réinitialisation (session de récupération).
class NewPasswordPage extends ConsumerStatefulWidget {
  const NewPasswordPage({super.key});

  @override
  ConsumerState<NewPasswordPage> createState() => _NewPasswordPageState();
}

class _NewPasswordPageState extends ConsumerState<NewPasswordPage>
    with _Submitting {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    await run((auth) => auth.updatePassword(_password.text));
  }

  @override
  Widget build(BuildContext context) {
    return _AuthScaffold(
      title: 'Nouveau mot de passe',
      children: [
        Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.md,
            children: [
              _PasswordField(
                fieldKey: const ValueKey('new-password'),
                label: 'Nouveau mot de passe',
                controller: _password,
                validator: AuthValidators.password,
              ),
              _PasswordField(
                fieldKey: const ValueKey('new-password-confirmation'),
                label: 'Confirmation',
                controller: _confirmation,
                validator: (v) =>
                    AuthValidators.confirmation(v, _password.text),
                onSubmitted: _submit,
              ),
            ],
          ),
        ),
        if (error != null) _Message(error!),
        AppButton(
          label: 'Enregistrer le mot de passe',
          icon: Icons.check,
          isLoading: loading,
          onPressed: _submit,
          expand: true,
        ),
        AppButton(
          label: 'Annuler et se déconnecter',
          variant: AppButtonVariant.text,
          onPressed: () => run((auth) => auth.signOut()),
        ),
      ],
    );
  }
}

/// Application compilée sans configuration Supabase.
class SetupRequiredPage extends StatelessWidget {
  const SetupRequiredPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(AppSpacing.lg),
            child: AppEmptyState(
              icon: Icons.settings_suggest_outlined,
              title: 'Configuration requise',
              message:
                  'Cette version a été compilée sans connexion au serveur. '
                  'Recompilez avec --dart-define-from-file=supabase.env.json.',
            ),
          ),
        ),
      ),
    );
  }
}
