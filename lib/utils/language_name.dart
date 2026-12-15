String getLanguageName(String languageCode) {
  switch (languageCode) {
    case "en":
      return "English";
    case "es":
      return "Español";
    case "it":
      return "Italiano";
    case "ar":
      return "العربية";
    case "bn":
      return "বাংলা";
    case "de":
      return "Deutsch";
    case "fr":
      return "Français";
    case "hi":
      return "हिन्दी";
    case "id":
      return "Bahasa Indonesia";
    case "ja":
      return "日本語";
    case "pt":
      return "Português";
    case "ru":
      return "Русский";
    case "ur":
      return "اردو";
    case "zh":
      return "简体中文";
    default:
      return languageCode.toUpperCase();
  }
}
