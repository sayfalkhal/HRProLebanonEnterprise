// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class AppLocalizationsFr extends AppLocalizations {
  AppLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get appTitle => 'HR Pro Liban';

  @override
  String get workspace => 'Espace de travail';

  @override
  String get companies => 'Sociétés';

  @override
  String get companyDirectory => 'Répertoire des sociétés';

  @override
  String get companyIntro => 'Sociétés accessibles avec votre compte';

  @override
  String get companyCode => 'Code de la société';

  @override
  String get companyName => 'Nom de la société';

  @override
  String get username => 'Nom d’utilisateur';

  @override
  String get password => 'Mot de passe';

  @override
  String get signIn => 'Se connecter';

  @override
  String get signOut => 'Se déconnecter';

  @override
  String get signInHeading => 'Connectez-vous à votre espace';

  @override
  String get signInDetail =>
      'Utilisez le compte créé par votre administrateur.';

  @override
  String get language => 'Langue';

  @override
  String get english => 'English';

  @override
  String get arabic => 'العربية';

  @override
  String get french => 'Français';

  @override
  String get appearance => 'Apparence';

  @override
  String get systemTheme => 'Système';

  @override
  String get lightTheme => 'Clair';

  @override
  String get darkTheme => 'Sombre';

  @override
  String get retry => 'Réessayer';

  @override
  String get invalidCredentials => 'Vérifiez vos identifiants et réessayez.';

  @override
  String get serverUnavailable =>
      'Le serveur est indisponible. Vérifiez la connexion et réessayez.';

  @override
  String get sessionExpired => 'Votre session est terminée. Reconnectez-vous.';

  @override
  String get rateLimited =>
      'Trop de tentatives. Attendez une minute avant de réessayer.';

  @override
  String get requiredField => 'Ce champ est obligatoire.';

  @override
  String get noCompanies =>
      'Aucune société n’est accessible avec votre compte.';

  @override
  String get searchCompanies => 'Rechercher une société';

  @override
  String get noSearchResults => 'Aucune société ne correspond à la recherche.';

  @override
  String get refresh => 'Actualiser';

  @override
  String get branches => 'Succursales';

  @override
  String get addBranch => 'Ajouter une succursale';

  @override
  String get editBranch => 'Modifier la succursale';

  @override
  String get archiveBranch => 'Archiver la succursale';

  @override
  String get archiveBranchPrompt => 'Archiver cette succursale ?';

  @override
  String get archived => 'Archivée';

  @override
  String get noBranches => 'Cette société n’a aucune succursale.';

  @override
  String get branchCode => 'Code de la succursale';

  @override
  String get branchNameArabic => 'Nom de la succursale en arabe';

  @override
  String get branchNameEnglish => 'Nom de la succursale en anglais';

  @override
  String get branchNameFrench => 'Nom de la succursale en français';

  @override
  String get invalidBranchCode =>
      'Saisissez de 2 à 20 lettres, chiffres, tirets ou traits de soulignement.';

  @override
  String get save => 'Enregistrer';

  @override
  String get cancel => 'Annuler';

  @override
  String get accessDenied =>
      'Vous n’êtes pas autorisé à effectuer cette action.';

  @override
  String get branchConflict =>
      'Le code est déjà utilisé ou la succursale a changé. Actualisez puis réessayez.';

  @override
  String get branchHasActiveEmployees =>
      'Cette succursale a encore des employés actifs affectés. Réaffectez-les avant de l’archiver.';

  @override
  String get addCompany => 'Créer une société';

  @override
  String get editCompany => 'Modifier la société';

  @override
  String get archiveCompany => 'Archiver la société';

  @override
  String get archiveCompanyPrompt =>
      'La société et ses agences disparaîtront du répertoire actif. Leurs données seront conservées.';

  @override
  String get companyProfile => 'Fiche société';

  @override
  String get nameArabic => 'Nom arabe';

  @override
  String get nameEnglish => 'Nom anglais';

  @override
  String get nameFrench => 'Nom français';

  @override
  String get taxNumber => 'Numéro fiscal';

  @override
  String get registrationNumber => 'Numéro de registre du commerce';

  @override
  String get nssfNumber => 'Numéro d’immatriculation CNSS';

  @override
  String get companyAddress => 'Adresse';

  @override
  String get companyPhone => 'Téléphone';

  @override
  String get companyCurrency => 'Devise de la société';

  @override
  String get invalidCurrency =>
      'Saisissez un code devise de trois lettres, par exemple LBP ou USD.';

  @override
  String get companyConflict =>
      'La fiche a changé ou le code est déjà utilisé. Actualisez le répertoire et vérifiez le code.';

  @override
  String get close => 'Fermer';

  @override
  String get organizationUnits => 'Structure organisationnelle';

  @override
  String get organizationIntro =>
      'Départements, sections, équipes et centres de coût';

  @override
  String get emptyOrganization =>
      'Aucune unité organisationnelle n’a été ajoutée.';

  @override
  String get addOrganizationUnit => 'Ajouter une unité';

  @override
  String get editOrganizationUnit => 'Modifier l’unité';

  @override
  String get archiveOrganizationUnit => 'Archiver l’unité';

  @override
  String get archiveOrganizationPrompt =>
      'Archivez les unités enfants actives avant celle-ci. Les dossiers seront conservés.';

  @override
  String get department => 'Département';

  @override
  String get section => 'Section';

  @override
  String get team => 'Équipe';

  @override
  String get costCenter => 'Centre de coût';

  @override
  String get organizationLevel => 'Type d’unité';

  @override
  String get parentUnit => 'Unité parente';

  @override
  String get companyWide => 'Toutes les agences';

  @override
  String get organizationCode => 'Code de l’unité';

  @override
  String get unitNameArabic => 'Nom arabe';

  @override
  String get unitNameEnglish => 'Nom anglais';

  @override
  String get unitNameFrench => 'Nom français';

  @override
  String get organizationConflict =>
      'Le code existe, le parent a changé ou des unités enfants sont actives. Actualisez puis réessayez.';

  @override
  String get organizationUnitHasActiveEmployees =>
      'Cette unité organisationnelle a encore des employés actifs affectés. Réaffectez-les avant de l’archiver.';

  @override
  String get organizationMoveSubtreeTitle =>
      'Déplacer la sous-arborescence organisationnelle';

  @override
  String get organizationMoveSubtreeConfirmation =>
      'Cette action déplace cette unité et toutes ses unités descendantes vers '
      'l’agence sélectionnée. Les employés ne sont pas déplacés. Transférez '
      'd’abord les affectations courantes admissibles via Répertoire des '
      'employés → Transférer un employé (F16). Demandez à un administrateur '
      'autorisé comment résoudre tout lien d’un ancien employé avant de continuer.';

  @override
  String get organizationMoveSubtreeAction => 'Déplacer la structure';

  @override
  String get organizationSubtreeHasCurrentAssignments =>
      'Des affectations courantes d’employés subsistent dans cette structure. '
      'Transférez les employés admissibles via Répertoire des employés → '
      'Transférer un employé (F16). Demandez à un administrateur autorisé '
      'comment résoudre les liens courants d’anciens employés, puis actualisez '
      'et réessayez. Le déplacement ne modifie pas les affectations des employés.';

  @override
  String get organizationRefreshAndRetry =>
      'La structure organisationnelle a changé ou le déplacement entre en '
      'conflit avec sa structure. Actualisez le répertoire puis réessayez.';

  @override
  String get organizationSubtreeTooLarge =>
      'Cette structure organisationnelle est trop grande pour être déplacée en '
      'une seule requête. Contactez votre administrateur.';

  @override
  String get dailyOvertimeMinimum =>
      'Minimum quotidien d’heures supplémentaires';

  @override
  String get dailyOvertimeMinimumInput =>
      'Minimum quotidien à réviser (0–1440 min)';

  @override
  String get dailyOvertimeMinimumInvalid =>
      'Saisissez un minimum quotidien compris entre 0 et 1440 minutes.';

  @override
  String get dailyOvertimeMinimumHelp =>
      'Le total journalier devient admissible à la révision dès que le minimum est atteint. Saisissez zéro pour désactiver le seuil.';

  @override
  String get dailyOvertimeMinimumDisabled => 'Désactivé';

  @override
  String dailyOvertimeMinimumMinutes(int count) {
    return '$count min';
  }

  @override
  String get dailyOvertimeBelowMinimum =>
      'Heures supplémentaires sous le minimum';

  @override
  String dailyOvertimeBelowMinimumDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count jours',
      one: '1 jour',
    );
    return '$_temp0';
  }

  @override
  String get dailyOvertimeCandidate =>
      'Heures supplémentaires avant application du seuil';

  @override
  String get dailyOvertimeMinimumCheck => 'Vérification du seuil';

  @override
  String get dailyOvertimeQualifies => 'Admissible à la révision';

  @override
  String get dailyOvertimeDoesNotQualify =>
      'Sous le minimum admissible à la révision';

  @override
  String get overtimeFactors => 'Coefficients d’heures supplémentaires';

  @override
  String get overtimeWorkdayFactor => 'Coefficient du jour ouvré';

  @override
  String get overtimeWeeklyRestFactor => 'Coefficient du repos hebdomadaire';

  @override
  String get overtimeCompanyHolidayFactor =>
      'Coefficient du jour férié d’entreprise';

  @override
  String get overtimeFactorHelp =>
      'Saisissez 1 pour conserver les minutes d’origine. Le coefficient s’applique aux minutes admissibles à la révision.';

  @override
  String get overtimeFactorInvalid =>
      'Saisissez un coefficient positif avec jusqu’à trois chiffres avant la virgule et quatre après.';

  @override
  String get overtimeWeightedReviewable =>
      'Heures supplémentaires pondérées admissibles';

  @override
  String get overtimeWeightedRequested => 'Minutes pondérées demandées';

  @override
  String get overtimeWeightedApproved => 'Minutes pondérées approuvées';

  @override
  String get overtimeMultiplier => 'Coefficient d’heures supplémentaires';

  @override
  String get overtimeWeightedMinutesUnit => 'min';

  @override
  String get scheduleAffectsClosedAttendance =>
      'Ce changement de service touche une période de présence clôturée. Modifiez la date d’effet ou rouvrez la période depuis la révision des présences.';

  @override
  String get oneDaySchedule => 'Horaire pour une journée';

  @override
  String get oneDayAction => 'Horaire pour la date';

  @override
  String get oneDayWork => 'Affecter un service';

  @override
  String get oneDayRest => 'Définir un jour de repos';

  @override
  String get oneDayRestore => 'Reprendre l’horaire habituel';

  @override
  String get oneDayHelp =>
      'Affectez un service ou un repos à la date choisie, y compris les jours fériés configurés.';

  @override
  String get oneDayDate => 'Date choisie · AAAA-MM-JJ';

  @override
  String get oneDayScheduleHistory => 'Historique des horaires ponctuels';

  @override
  String get oneDayWorkApplied => 'Service ponctuel';

  @override
  String get oneDayRestApplied => 'Repos ponctuel';

  @override
  String get workCalendar => 'Calendrier des horaires';

  @override
  String get workCalendarWeek => 'Semaine';

  @override
  String get workCalendarMonth => 'Mois';

  @override
  String get workCalendarPrevious => 'Période précédente';

  @override
  String get workCalendarNext => 'Période suivante';

  @override
  String get workCalendarAllBranches => 'Toutes les succursales';

  @override
  String get workCalendarEmpty => 'Aucun salarié dans cette vue';

  @override
  String get workCalendarEmployee => 'Salarié';

  @override
  String get workCalendarScheduled => 'Service planifié';

  @override
  String get workCalendarHolidayWork => 'Service un jour férié';

  @override
  String get workCalendarFlexible => 'Horaire flexible';

  @override
  String get workCalendarHoliday => 'Jour férié';

  @override
  String get workCalendarRest => 'Repos';

  @override
  String get workCalendarNoSchedule => 'Sans horaire';

  @override
  String get workCalendarPreviousPage => 'Page précédente des salariés';

  @override
  String get workCalendarNextPage => 'Page suivante des salariés';

  @override
  String workCalendarPage(int page) {
    return 'Page $page';
  }

  @override
  String get attendanceInitialLoading =>
      'Chargement des présences…';

  @override
  String get attendanceQueueLoading =>
      'Chargement de la file…';

  @override
  String get unmappedQueueEmpty =>
      'Aucun mouvement de présence non associé n’est disponible pour cette succursale.';

  @override
  String get correctionQueueEmpty =>
      'Aucune demande de correction de présence n’est disponible pour cette succursale.';

  @override
  String get attendancePreviousPage =>
      'Page précédente';

  @override
  String get attendanceNextPage =>
      'Page suivante';

  @override
  String attendanceQueuePage(int total, int page, int pages) {
    return '$total · $page / $pages';
  }

  @override
  String get workScheduleOverlap =>
      'L’horaire proposé chevauche un autre service.';

  @override
  String workScheduleOverlapAt(String date, String startTime, String endTime) {
    return 'Chevauchement le $date de $startTime à $endTime.';
  }

  @override
  String workCalendarOverlap(String dates) {
    return 'Chevauchement avec le $dates';
  }

  @override
  String get employeeDocumentListFailed =>
      'Impossible de charger les documents du personnel. Vérifiez la connexion et réessayez.';

  @override
  String get employeeDocumentUploadFailed =>
      'Impossible de téléverser le document. Vérifiez la connexion et réessayez.';

  @override
  String get employeeDocumentDownloadFailed =>
      'Impossible de télécharger le document. Vérifiez la connexion et réessayez.';

  @override
  String get employeeDocumentSaveFailed =>
      'Impossible d’enregistrer le document à l’emplacement choisi. Choisissez un autre emplacement et réessayez.';

  @override
  String get employeeDocumentArchiveFailed =>
      'Impossible d’archiver le document. Il reste dans la liste ; réessayez lorsque la connexion sera disponible.';

  @override
  String get employeeDocumentConflict =>
      'Le document a changé. Actualisez la liste avant de réessayer.';

  @override
  String get employeeDocumentUploadConflict =>
      'Le dossier du salarié a changé. Rouvrez-le avant le téléversement.';

  @override
  String get employeeDocumentArchiveConflict =>
      'Le document a changé et n’a pas été archivé. Il reste dans la liste ; actualisez avant de réessayer.';

  @override
  String get employeeDocumentArchiveDenied =>
      'Vous n’avez pas le droit d’archiver ce document. Il reste dans la liste.';

  @override
  String get employeeDocumentInvalidUpload =>
      'Ce fichier ne peut pas être téléversé. Choisissez un PDF, JPG ou PNG valide de 10 Mo maximum.';

  @override
  String get employeeDocumentFileOpenFailed =>
      'Impossible de lire le fichier choisi. Sélectionnez-le à nouveau ou vérifiez les accès.';

  @override
  String get contractExpiryUpcoming => 'Contrats arrivant prochainement à échéance';

  @override
  String get contractExpiryLoadMore => 'Charger la suite';

  @override
  String get contractExpiryLoadFailed =>
      'Impossible de charger les alertes d’expiration des contrats. Actualisez ou réessayez de charger la suite.';
}
