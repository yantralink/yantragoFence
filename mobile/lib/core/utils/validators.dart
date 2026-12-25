import 'dart:convert';

/// Input validators — form field validation helpers.
///
/// Validators return a [ValidationErrorCode] instead of English text so
/// the widget layer maps codes to localized messages (see
/// validationErrorMessage in validation_error_messages.dart). A null
/// return means the value is valid.
enum ValidationErrorCode {
  emailRequired,
  emailInvalid,
  passwordRequired,
  passwordTooShort,
  passwordTooLong,
  passwordsDoNotMatch,
  requiredField,
  imeiRequired,
  imeiInvalid,
  imeiDigits,
  phoneRequired,
  phoneInvalid,
  recoveryMobile,
  recoveryOtp,
  recoveryPasswordShort,
  recoveryPasswordLong,
}

class Validators {
  Validators._();

  static ValidationErrorCode? recoveryMobile(String value) =>
      RegExp(r'^[6-9][0-9]{9}$').hasMatch(value)
      ? null
      : ValidationErrorCode.recoveryMobile;

  static ValidationErrorCode? recoveryOtp(String value) =>
      RegExp(r'^[0-9]{6}$').hasMatch(value)
      ? null
      : ValidationErrorCode.recoveryOtp;

  /// Mirrors the backend recovery password rules: at least 8 Unicode
  /// code points (runes in Dart) and at most 72 UTF-8 bytes — matching
  /// ResetPasswordRequest.isPasswordLengthValid exactly so the app never
  /// offers a password the server would reject.
  static ValidationErrorCode? recoveryPassword(String? value) {
    if (value == null || value.isEmpty || value.trim().isEmpty) {
      return ValidationErrorCode.passwordRequired;
    }
    if (value.runes.length < 8) {
      return ValidationErrorCode.recoveryPasswordShort;
    }
    if (utf8.encode(value).length > 72) {
      return ValidationErrorCode.recoveryPasswordLong;
    }
    return null;
  }

  static ValidationErrorCode? email(String? value) {
    if (value == null || value.isEmpty) {
      return ValidationErrorCode.emailRequired;
    }
    final regex = RegExp(r'^[\w\.-]+@[\w\.-]+\.\w+$');
    if (!regex.hasMatch(value)) {
      return ValidationErrorCode.emailInvalid;
    }
    return null;
  }

  static ValidationErrorCode? password(String? value, {int? maxLength}) {
    if (value == null || value.isEmpty) {
      return ValidationErrorCode.passwordRequired;
    }
    if (value.length < 6) {
      return ValidationErrorCode.passwordTooShort;
    }
    if (maxLength != null && value.length > maxLength) {
      return ValidationErrorCode.passwordTooLong;
    }
    return null;
  }

  static ValidationErrorCode? passwordConfirmation(
    String? value,
    String? password,
  ) {
    if (value == null || value.isEmpty) {
      return ValidationErrorCode.requiredField;
    }
    if (value != password) {
      return ValidationErrorCode.passwordsDoNotMatch;
    }
    return null;
  }

  static ValidationErrorCode? required(String? value) {
    if (value == null || value.isEmpty) {
      return ValidationErrorCode.requiredField;
    }
    return null;
  }

  static ValidationErrorCode? imei(String? value) {
    if (value == null || value.isEmpty) {
      return ValidationErrorCode.imeiRequired;
    }
    if (value.length != 15) {
      return ValidationErrorCode.imeiInvalid;
    }
    if (!RegExp(r'^\d+$').hasMatch(value)) {
      return ValidationErrorCode.imeiDigits;
    }
    return null;
  }

  static ValidationErrorCode? phone(String? value) {
    if (value == null || value.isEmpty) {
      return ValidationErrorCode.phoneRequired;
    }
    if (!RegExp(r'^\+?[\d\s-]{10,15}$').hasMatch(value)) {
      return ValidationErrorCode.phoneInvalid;
    }
    return null;
  }
}
