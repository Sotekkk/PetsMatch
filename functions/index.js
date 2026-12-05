
const stripeFunctions = require("./stripe");
const alertesFunctions = require("./alertes");
const agendaFunctions = require("./agenda");
const rdvRemindersFunctions = require("./rdv_reminders");
const vetNotifFunctions = require("./vet_notifications");
const chaleursFunctions = require("./chaleurs");
const protocolesFunctions = require("./protocoles");
const presenceAssoFunctions = require("./presence_association");
const retraiteFunctions = require("./retraite");
const tachesFunctions = require("./taches");
const employesFunctions = require("./employes");
const santeFunctions = require("./sante");
const annonceFunctions = require("./annonces");
const matchFunctions = require("./match");
const marketplaceBillingFunctions = require("./marketplace_billing");
const retardFunctions = require("./retard");
const retardsAutoFunctions = require("./retards_auto");
const pensionFunctions = require("./pension");
const cessionSterilisationFunctions = require("./cession_sterilisation");
const abonnementFunctions = require("./abonnements");
const storiesCleanupFunctions = require("./stories_cleanup");
const livraisonsPhotoFunctions = require("./livraisons_photo");
const parseCarnetDocumentFunctions = require("./parse_carnet_document");
const inscriptionFunctions = require("./inscription");
const moderationFunctions = require("./moderation");

// Stripe + messagerie
exports.createStripePaymentIntent = stripeFunctions.createStripePaymentIntent;
exports.createCreditPaymentIntent = stripeFunctions.createCreditPaymentIntent;
exports.confirmCreditPayment = stripeFunctions.confirmCreditPayment;
exports.createStripeSubscription = stripeFunctions.createStripeSubscription;
exports.cancelStripeSubscription = stripeFunctions.cancelStripeSubscription;
exports.stripeWebhook = stripeFunctions.stripeWebhook;
exports.sendNotificationOnNewMessage = stripeFunctions.sendNotificationOnNewMessage;
exports.sendPushNotification = stripeFunctions.sendPushNotification;

// Alertes perdus + likes + trouvés
exports.notifyUsersNearLostAnimal = alertesFunctions.notifyUsersNearLostAnimal;
exports.sendLikeNotification = alertesFunctions.sendLikeNotification;
exports.notifyPlaceFavori = alertesFunctions.notifyPlaceFavori;
exports.notifyNearFoundAnimal = alertesFunctions.notifyNearFoundAnimal;
exports.notifyAnimalOwner = alertesFunctions.notifyAnimalOwner;

// Vétérinaire — notification propriétaire à l'ajout d'entrée carnet
exports.notifyOwnerVetEntry = vetNotifFunctions.notifyOwnerVetEntry;

// Agenda — rappels RDV + notifications RDV + mise-bas
exports.sendRdvReminders = rdvRemindersFunctions.sendRdvReminders;
exports.sendCoursCollectifReminders = rdvRemindersFunctions.sendCoursCollectifReminders;
exports.sendAgendaRappels = rdvRemindersFunctions.sendAgendaRappels;
exports.sendTachesRappels = rdvRemindersFunctions.sendTachesRappels;
exports.etendreCreneauxRecurrents = rdvRemindersFunctions.etendreCreneauxRecurrents;
exports.sendStockageReleve = require("./stockage").sendStockageReleve;
exports.notifyProNewRdv = agendaFunctions.notifyProNewRdv;
exports.sendMiseBasReminders = agendaFunctions.sendMiseBasReminders;
exports.sendChirurgieReminders = agendaFunctions.sendChirurgieReminders;
exports.sendExerciceReminders = agendaFunctions.sendExerciceReminders;
exports.generateCoursCollectifsOccurrences = agendaFunctions.generateCoursCollectifsOccurrences;

// Chaleurs — alertes quotidiennes éleveurs
exports.sendChaleursNotifications = chaleursFunctions.sendChaleursNotifications;
exports.sendProtocolesDuJour = protocolesFunctions.sendProtocolesDuJour;
exports.genererTachesPresenceAssociation = presenceAssoFunctions.genererTachesPresenceAssociation;

// Retraite reproductive — alertes J-30 et J-0
exports.sendRetraiteReminders = retraiteFunctions.sendRetraiteReminders;

// Tâches employés — push FCM à l'assignation
exports.notifyTacheAssignee = tachesFunctions.notifyTacheAssignee;

// Employés — push FCM à l'ajout dans un élevage
exports.notifyEmployeeAdded = employesFunctions.notifyEmployeeAdded;

// Santé — rappels vaccins, vermifuges, antiparasitaires (J-7, J-1, J-0)
exports.sendSanteReminders = santeFunctions.sendSanteReminders;

// Santé — rappels récurrents de traitement (ex: piqûre tous les 3 jours)
exports.sendTraitementReminders = santeFunctions.sendTraitementReminders;

// Inventaire — rappels de stock bas tant que non réapprovisionné
exports.sendInventaireReminders = santeFunctions.sendInventaireReminders;

// Suivi morphologique — envoi manuel au propriétaire (bouton "Envoyer au client")
exports.notifyOwnerMorphoBilan = santeFunctions.notifyOwnerMorphoBilan;

// Annonces — expiration auto + rappels J-7 et J-1
exports.sendAnnonceExpirationReminders = annonceFunctions.sendAnnonceExpirationReminders;
exports.processAbonnementsExpiration = abonnementFunctions.processAbonnementsExpiration;

// Matching perdu ↔ trouvé — score pondéré + notification ≥ 90%
exports.matchLostFound = matchFunctions.matchLostFound;

// Marketplace — facturation Stripe mensuelle + manuel
exports.marketplaceBillingMonthly = marketplaceBillingFunctions.marketplaceBillingMonthly;
exports.marketplaceBillingManual = marketplaceBillingFunctions.marketplaceBillingManual;

// Agenda — alertes retard pro (VET07)
exports.sendRetardNotification = retardFunctions.sendRetardNotification;
// Clinique : retards en cascade → clients prévenus dès 30 min (réglage du profil)
exports.sendRetardsAutomatiques = retardsAutoFunctions.sendRetardsAutomatiques;

// Pension — rappels quotidiens de sortie en retard tant que non loggée
exports.sendPensionSortieReminders = pensionFunctions.sendPensionSortieReminders;

// Cession — condition de stérilisation : rappels J-30/J-7/J-48h/J-0 puis
// quotidiens au propriétaire + éleveur tant que non faite/validée
exports.sendSterilisationReminders = cessionSterilisationFunctions.sendSterilisationReminders;

// Cession — anniversaires des chiots cédés : rappel éleveur + message auto
exports.sendCessionBirthdayReminders = cessionSterilisationFunctions.sendCessionBirthdayReminders;

// Particulier — « Joyeux anniversaire <animal> ! » le jour de ses X ans
exports.sendAnimalBirthdayParticulier = cessionSterilisationFunctions.sendAnimalBirthdayParticulier;
// Documents de la fiche animal : retirés à l'expiration, prévenus à J-30, J-7, J-1.
exports.sendDocumentExpiryReminders = cessionSterilisationFunctions.sendDocumentExpiryReminders;

// Stories Pets Social — purge 24h
exports.cleanupExpiredStories = storiesCleanupFunctions.cleanupExpiredStories;
exports.purgerLivraisonsPhoto = livraisonsPhotoFunctions.purgerLivraisonsPhoto;

// Carnet de santé — import IA photo/PDF (ordonnance, CR, carnet vaccinal...)
exports.parseCarnetDocument = parseCarnetDocumentFunctions.parseCarnetDocument;

// Inscriptions jamais validées : adresse libérée à la nouvelle tentative + purge quotidienne.
exports.libererEmailInscription = inscriptionFunctions.libererEmailInscription;
exports.purgerInscriptionsAbandonnees = inscriptionFunctions.purgerInscriptionsAbandonnees;
exports.changerEmailInscription = inscriptionFunctions.changerEmailInscription;
exports.inscriptionsNonValidees = inscriptionFunctions.inscriptionsNonValidees;
exports.validerLienInscription = inscriptionFunctions.validerLienInscription;
exports.leverSuspensionsExpirees = moderationFunctions.leverSuspensionsExpirees;
