String getLanguageName(String languageCode) {
  switch (languageCode) {
    case "en":
      return "English";
    case "es":
      return "Español";
    case "it":
      return "Italiano";
    default:
      return languageCode.toUpperCase();
  }
}
