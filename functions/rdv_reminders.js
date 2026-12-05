const functions = require("firebase-functions/v1");
const admin = require("firebase-admin");
const https = require("https");
const {sendPush} = require("./push_helpers");

if (!admin.apps.length) admin.initializeApp();

// Clé Supabase via config.js (functions/.env.<projectId>) — l'ancien repli
// sur functions.config() était vide sur ce projet (401 → aucun rappel).
const {SUPABASE_URL, SUPABASE_AUTH_HEADERS, INTERNAL_API_SECRET} = require("./config");

// Site pour l'email de rappel des clients sans compte PetsMatch.
const SITE_URL = process.env.SITE_URL ||
    (functions.config().site || {}).url ||
    "https://petsmatchapp.com";

/** POST JSON vers une route du site (ex. /api/rdv/reminder-email). */
function sitePost(path, payload) {
    return new Promise((resolve) => {
        try {
            const body = JSON.stringify(payload);
            const u = new URL(`${SITE_URL}${path}`);
            const req = https.request({
                hostname: u.hostname,
                path: u.pathname + u.search,
                method: "POST",
                headers: {
                    "Content-Type": "application/json",
                    "Content-Length": Buffer.byteLength(body),
                    // Appel serveur → serveur : secret partagé avec le site
                    // (INTERNAL_API_SECRET, website/src/lib/server-auth.ts).
                    ...(INTERNAL_API_SECRET ? {"x-internal-secret": INTERNAL_API_SECRET} : {}),
                },
            }, (res) => {
                res.on("data", () => {});
                res.on("end", resolve);
            });
            req.on("error", () => resolve());
            req.write(body);
            req.end();
        } catch (e) {
            resolve();
        }
    });
}

/** GET from Supabase via REST */
async function supabaseGet(path) {
    return new Promise((resolve, reject) => {
        const options = {
            hostname: new URL(SUPABASE_URL).hostname,
            path: `/rest/v1/${path}`,
            method: "GET",
            headers: {
                ...SUPABASE_AUTH_HEADERS,
                "Accept": "application/json",
            },
        };
        const req = https.request(options, (res) => {
            let data = "";
            res.on("data", (c) => data += c);
            res.on("end", () => {
                if (res.statusCode >= 200 && res.statusCode < 300) {
                    try {
                        resolve(JSON.parse(data));
                    } catch (e) {
                        reject(e);
                    }
                } else {
                    reject(new Error(`Supabase GET ${path}: ${res.statusCode} — ${data}`));
                }
            });
        });
        req.on("error", reject);
        req.end();
    });
}

/** PATCH a single row in Supabase */
async function supabasePatch(table, id, body) {
    return new Promise((resolve, reject) => {
        const bodyStr = JSON.stringify(body);
        const options = {
            hostname: new URL(SUPABASE_URL).hostname,
            path: `/rest/v1/${table}?id=eq.${id}`,
            method: "PATCH",
            headers: {
                "Content-Type": "application/json",
                "Content-Length": Buffer.byteLength(bodyStr),
                ...SUPABASE_AUTH_HEADERS,
                "Prefer": "return=minimal",
            },
        };
        const req = https.request(options, (res) => {
            res.resume();
            res.on("end", () => resolve());
        });
        req.on("error", reject);
        req.write(bodyStr);
        req.end();
    });
}

/** INSERT into Supabase */
async function supabaseInsert(table, rows) {
    return new Promise((resolve, reject) => {
        const body = JSON.stringify(rows);
        const options = {
            hostname: new URL(SUPABASE_URL).hostname,
            path: `/rest/v1/${table}`,
            method: "POST",
            headers: {
                "Content-Type": "application/json",
                "Content-Length": Buffer.byteLength(body),
                ...SUPABASE_AUTH_HEADERS,
                "Prefer": "return=minimal",
            },
        };
        const req = https.request(options, (res) => {
            res.resume();
            res.on("end", () => {
                if (res.statusCode >= 200 && res.statusCode < 300) resolve();
                else reject(new Error(`Supabase insert ${table}: ${res.statusCode}`));
            });
        });
        req.on("error", reject);
        req.write(body);
        req.end();
    });
}

/**
 * Envoie les rappels FCM + in-app pour les RDVs à venir.
 * Fenêtre 1h : entre now+55min et now+65min (reminder_1h_sent = false)
 * Fenêtre 15min : entre now+10min et now+20min (reminder_15min_sent = false)
 * Tourne toutes les 5 minutes.
 */
exports.sendRdvReminders = functions
    .region("europe-west1")
    .pubsub.schedule("every 5 minutes")
    .timeZone("Europe/Paris")
    .onRun(async () => {
        const now = new Date();
        const fmtISO = (d) => d.toISOString();

        // Fenêtres de rappel : 24 h, 1 h, 30 min avant le RDV.
        const windows = [
            {
                label: "24h",
                echeance: "24h",
                from: fmtISO(new Date(now.getTime() + (24 * 60 - 5) * 60 * 1000)),
                to: fmtISO(new Date(now.getTime() + (24 * 60 + 5) * 60 * 1000)),
                sentField: "reminder_24h_sent",
                title: "RDV demain",
                body: (proName, motif) =>
                    `Rappel : votre RDV avec ${proName} est demain${motif ? ` — ${motif}` : ""}.`,
                proTitle: "Visite demain",
                proBody: (who, extra) =>
                    `Rappel : visite avec ${who} demain${extra ? ` — ${extra}` : ""}.`,
            },
            {
                label: "1h",
                echeance: "1h",
                from: fmtISO(new Date(now.getTime() + 55 * 60 * 1000)),
                to: fmtISO(new Date(now.getTime() + 65 * 60 * 1000)),
                sentField: "reminder_1h_sent",
                title: "RDV dans 1 heure",
                body: (proName, motif) =>
                    `Votre RDV avec ${proName} est dans 1 heure${motif ? ` — ${motif}` : ""}.`,
                proTitle: "Visite dans 1 heure",
                proBody: (who, extra) =>
                    `Visite avec ${who} dans 1 heure${extra ? ` — ${extra}` : ""}.`,
            },
            {
                label: "30min",
                echeance: "30min",
                from: fmtISO(new Date(now.getTime() + 25 * 60 * 1000)),
                to: fmtISO(new Date(now.getTime() + 35 * 60 * 1000)),
                sentField: "reminder_30min_sent",
                title: "RDV dans 30 minutes",
                body: (proName, motif) =>
                    `Votre RDV avec ${proName} commence dans 30 minutes${motif ? ` — ${motif}` : ""}.`,
                proTitle: "Visite dans 30 minutes",
                proBody: (who, extra) =>
                    `Visite avec ${who} dans 30 minutes${extra ? ` — ${extra}` : ""}.`,
            },
        ];

        for (const win of windows) {
            let rdvs;
            try {
                const cols = "id,client_uid,client_profile_id,client_email_manuel," +
                    "client_nom_manuel,pro_uid,pro_profile_id,animal_id,animal_nom_manuel," +
                    "motif,date_heure,duree_minutes,lieu";
                const qs = `statut=eq.confirme` +
                    `&date_heure=gte.${encodeURIComponent(win.from)}` +
                    `&date_heure=lte.${encodeURIComponent(win.to)}` +
                    `&${win.sentField}=eq.false&select=${cols}`;
                rdvs = await supabaseGet(`rdv?${qs}`);
            } catch (e) {
                console.error(`sendRdvReminders [${win.label}] fetch error:`, e);
                continue;
            }

            for (const rdv of rdvs) {
                try {
                    const proDoc = await admin.firestore()
                        .collection("users").doc(rdv.pro_uid).get();
                    const proData = proDoc.exists ? proDoc.data() : {};

                    // Nom du pro : celui du PROFIL concerné par le RDV
                    // (user_profiles.pro_profile_id) — un compte multi-profils
                    // ne doit pas afficher "Pomsky de la Luna" pour un RDV
                    // pet-sitter. Repli sur le doc Firestore si pas de profil.
                    let proName = "";
                    if (rdv.pro_profile_id) {
                        try {
                            const rows = await supabaseGet(
                                `user_profiles?id=eq.${rdv.pro_profile_id}` +
                                `&select=nom,firstname,lastname&limit=1`);
                            const p = rows && rows[0];
                            if (p) {
                                const fallbackName =
                                    `${p.firstname || ""} ${p.lastname || ""}`.trim();
                                proName = (p.nom || fallbackName).trim();
                            }
                        } catch (e) {
                            // repli ci-dessous
                        }
                    }
                    if (!proName) {
                        proName = proData.nameElevage || proData.professionPro || "votre praticien";
                    }

                    const title = win.title;
                    const body = win.body(proName, rdv.motif);

                    if (rdv.client_uid) {
                        // Client avec compte : notif in-app + push FCM
                        await supabaseInsert("notifications", [{
                            uid: rdv.client_uid,
                            type: "rdv_rappel",
                            title: title,
                            body: body,
                            data: {rdv_id: rdv.id, echeance: win.echeance},
                            read: false,
                            ...(rdv.client_profile_id ? {profile_id: rdv.client_profile_id} : {}),
                        }]);

                        await sendPush(rdv.client_uid, title, body,
                            {type: "rdv_rappel", rdv_id: rdv.id},
                            {profileId: rdv.client_profile_id || null});
                    } else if (rdv.client_email_manuel) {
                        // Client sans compte : email de rappel
                        await sitePost("/api/rdv/reminder-email", {
                            email: rdv.client_email_manuel,
                            client_nom: rdv.client_nom_manuel || "",
                            pro_nom: proName,
                            date_heure: rdv.date_heure,
                            motif: rdv.motif || null,
                            duree_minutes: rdv.duree_minutes || null,
                            lieu: rdv.lieu || null,
                            echeance: win.echeance,
                        });
                    }

                    // ── Rappel au PRO (petsitter, véto, éducateur…) ──
                    try {
                        // Nom du client : profil CLIENT du RDV (client_profile_id)
                        // en priorité — un client multi-profils ne doit pas
                        // s'afficher « Pomsky de la Luna » (son profil éleveur).
                        let who = rdv.client_nom_manuel || "";
                        if (!who && rdv.client_profile_id) {
                            const rows = await supabaseGet(
                                `user_profiles?id=eq.${rdv.client_profile_id}` +
                                `&select=firstname,lastname,nom&limit=1`);
                            const c = rows && rows[0];
                            if (c) {
                                who = (c.nom ||
                                    `${c.firstname || ""} ${c.lastname || ""}`).trim();
                            }
                        }
                        if (!who && rdv.client_uid) {
                            const rows = await supabaseGet(
                                `user_profiles?uid=eq.${rdv.client_uid}` +
                                `&profile_type=eq.particulier&order=is_main.desc&limit=1` +
                                `&select=firstname,lastname,nom`);
                            const c = rows && rows[0];
                            if (c) {
                                who = (c.nom ||
                                    `${c.firstname || ""} ${c.lastname || ""}`).trim();
                            }
                        }
                        who = who || "un client";

                        let animalNom = rdv.animal_nom_manuel || "";
                        if (!animalNom && rdv.animal_id) {
                            const arows = await supabaseGet(
                                `animaux?id=eq.${encodeURIComponent(rdv.animal_id)}&select=nom&limit=1`);
                            if (arows && arows[0]) animalNom = arows[0].nom || "";
                        }
                        const extra = [animalNom, rdv.lieu].filter(Boolean).join(" · ");

                        const proTitle = win.proTitle || win.title;
                        const proBody = win.proBody ?
                            win.proBody(who, extra) :
                            `Rappel : visite avec ${who}${extra ? ` — ${extra}` : ""}.`;

                        await supabaseInsert("notifications", [{
                            uid: rdv.pro_uid,
                            type: "rdv_rappel",
                            title: proTitle,
                            body: proBody,
                            data: {rdv_id: rdv.id, echeance: win.echeance, role: "pro"},
                            read: false,
                            ...(rdv.pro_profile_id ? {profile_id: rdv.pro_profile_id} : {}),
                        }]);

                        await sendPush(rdv.pro_uid, proTitle, proBody,
                            {type: "rdv_rappel", rdv_id: rdv.id, role: "pro"},
                            {profileId: rdv.pro_profile_id || null});
                    } catch (e) {
                        console.error(`sendRdvReminders [${win.label}] pro notif error ${rdv.id}:`, e);
                    }

                    // Marquer comme envoyé (évite les doublons)
                    await supabasePatch("rdv", rdv.id, {[win.sentField]: true});

                    const who = rdv.client_uid || rdv.client_email_manuel || "?";
                    console.log(`Rappel ${win.label} -> RDV ${rdv.id} (${who})`);
                } catch (e) {
                    console.error(`sendRdvReminders [${win.label}] error for RDV ${rdv.id}:`, e);
                }
            }
        }

        return null;
    });

/**
 * Rappels avant une séance de cours collectif (éducateur/comportementaliste)
 * — même mécanisme que sendRdvReminders (RDV individuels), qui ne couvrait
 * QUE la table `rdv` : les cours collectifs n'avaient aucun rappel
 * automatique réel malgré le type de notif "cours_collectif_rappel" déjà
 * géré côté appli/site (une route web /api/cron/rdv-reminders existait pour
 * ça, mais nécessite un déclencheur externe jamais mis en place — aucun
 * rappel n'a donc jamais été envoyé). Colonnes reminder_48h/24h/1h/15min_sent
 * déjà présentes sur cours_collectifs (migration_cours_collectifs_reminders.sql).
 */
exports.sendCoursCollectifReminders = functions
    .region("europe-west1")
    .pubsub.schedule("every 5 minutes")
    .timeZone("Europe/Paris")
    .onRun(async () => {
        const now = new Date();
        const fmtISO = (d) => d.toISOString();

        const windows = [
            {
                label: "48h", echeance: "48h",
                from: fmtISO(new Date(now.getTime() + (48 * 60 - 5) * 60 * 1000)),
                to: fmtISO(new Date(now.getTime() + (48 * 60 + 5) * 60 * 1000)),
                sentField: "reminder_48h_sent",
                title: "Rappel de cours dans 48h",
            },
            {
                label: "24h", echeance: "24h",
                from: fmtISO(new Date(now.getTime() + (24 * 60 - 5) * 60 * 1000)),
                to: fmtISO(new Date(now.getTime() + (24 * 60 + 5) * 60 * 1000)),
                sentField: "reminder_24h_sent",
                title: "Rappel de cours dans 24h",
            },
            {
                label: "1h", echeance: "1h",
                from: fmtISO(new Date(now.getTime() + 55 * 60 * 1000)),
                to: fmtISO(new Date(now.getTime() + 65 * 60 * 1000)),
                sentField: "reminder_1h_sent",
                title: "Rappel de cours dans 1 heure",
            },
            {
                label: "15min", echeance: "15min",
                from: fmtISO(new Date(now.getTime() + 10 * 60 * 1000)),
                to: fmtISO(new Date(now.getTime() + 20 * 60 * 1000)),
                sentField: "reminder_15min_sent",
                title: "Rappel de cours dans 15 minutes",
            },
        ];

        for (const win of windows) {
            let coursRows;
            try {
                const cols = "id,pro_uid,pro_profile_id,titre,date_heure,lieu";
                const qs = `statut=eq.planifie` +
                    `&date_heure=gte.${encodeURIComponent(win.from)}` +
                    `&date_heure=lte.${encodeURIComponent(win.to)}` +
                    `&${win.sentField}=eq.false&select=${cols}`;
                coursRows = await supabaseGet(`cours_collectifs?${qs}`);
            } catch (e) {
                console.error(`sendCoursCollectifReminders [${win.label}] fetch error:`, e);
                continue;
            }
            if (!coursRows || coursRows.length === 0) continue;

            for (const cours of coursRows) {
                try {
                    let participants = [];
                    try {
                        participants = await supabaseGet(
                            `cours_collectifs_participants?cours_id=eq.${cours.id}` +
                            `&statut=eq.inscrit&select=client_uid,client_profile_id`);
                    } catch (e) {
                        console.error(`sendCoursCollectifReminders [${win.label}] participants ${cours.id}:`, e);
                    }

                    const heureStr = new Date(cours.date_heure).toLocaleString("fr-FR", {
                        dateStyle: "short", timeStyle: "short", timeZone: "Europe/Paris",
                    });
                    const lieuTxt = cours.lieu ? ` (${cours.lieu})` : "";
                    const body = `"${cours.titre}"${lieuTxt} est prévu le ${heureStr}.`;

                    // Rappel au pro (éducateur/comportementaliste).
                    await supabaseInsert("notifications", [{
                        uid: cours.pro_uid,
                        type: "cours_collectif_rappel",
                        title: win.title,
                        body: body,
                        data: {cours_id: cours.id, echeance: win.echeance},
                        read: false,
                        ...(cours.pro_profile_id ? {profile_id: cours.pro_profile_id} : {}),
                    }]);
                    await sendPush(cours.pro_uid, win.title, body,
                        {type: "cours_collectif_rappel", cours_id: cours.id},
                        {profileId: cours.pro_profile_id || null});

                    // Rappel à chaque participant inscrit — une seule fois par
                    // personne : pas au pro s'il est aussi inscrit (déjà
                    // prévenu ci-dessus), ni deux fois à un client inscrit
                    // plusieurs fois (plusieurs chiens) — sinon doublons.
                    const dejaPrevenus = new Set([cours.pro_uid]);
                    for (const p of participants) {
                        if (!p.client_uid || dejaPrevenus.has(p.client_uid)) continue;
                        dejaPrevenus.add(p.client_uid);
                        await supabaseInsert("notifications", [{
                            uid: p.client_uid,
                            type: "cours_collectif_rappel",
                            title: win.title,
                            body: body,
                            data: {cours_id: cours.id, echeance: win.echeance},
                            read: false,
                            ...(p.client_profile_id ? {profile_id: p.client_profile_id} : {}),
                        }]);
                        await sendPush(p.client_uid, win.title, body,
                            {type: "cours_collectif_rappel", cours_id: cours.id},
                            {profileId: p.client_profile_id || null});
                    }

                    await supabasePatch("cours_collectifs", cours.id, {[win.sentField]: true});
                    console.log(`Rappel cours ${win.label} -> ${cours.id} (${participants.length} participant(s))`);
                } catch (e) {
                    console.error(`sendCoursCollectifReminders [${win.label}] error for ${cours.id}:`, e);
                }
            }
        }

        return null;
    });

/**
 * Pension (15/11/2026) — rappels des rendez-vous posés dans l'agenda du client
 * à l'acceptation d'un séjour (déposer / récupérer l'animal, essai) :
 * agenda_events.rappels_auto = true. Rappel la veille (dans les 24 h) puis
 * 30 min avant ; marqueurs rappel_veille_envoye / rappel_30min_envoye (remis
 * à false par le trigger quand la pension change l'heure).
 * Migration : supabase/migration_pension_agenda_client.sql.
 */
exports.sendAgendaRappels = functions
    .region("europe-west1")
    .pubsub.schedule("every 5 minutes")
    .timeZone("Europe/Paris")
    .onRun(async () => {
        const now = Date.now();
        const iso = (ms) => new Date(ms).toISOString();
        const quand = (d) => new Date(d).toLocaleString("fr-FR", {
            weekday: "long", day: "numeric", month: "long",
            hour: "2-digit", minute: "2-digit", timeZone: "Europe/Paris",
        });
        const fenetres = [
            // Veille : tout passage dans les 24 h (et à plus de 35 min) sans rappel.
            {
                champ: "rappel_veille_envoye",
                de: iso(now + 35 * 60 * 1000), a: iso(now + 24 * 3600 * 1000),
                titre: () => "Rappel pension",
                corps: (e) => `${e.titre} — ${quand(e.date_debut)}.`,
            },
            {
                champ: "rappel_30min_envoye",
                de: iso(now), a: iso(now + 35 * 60 * 1000),
                titre: () => "Dans 30 minutes",
                corps: (e) => `${e.titre} — à ${new Date(e.date_debut).toLocaleTimeString("fr-FR",
                    {hour: "2-digit", minute: "2-digit", timeZone: "Europe/Paris"})}.`,
            },
        ];
        let envoyes = 0;
        for (const f of fenetres) {
            let evts = [];
            try {
                evts = await supabaseGet("agenda_events?rappels_auto=eq.true" +
                    `&${f.champ}=eq.false` +
                    `&date_debut=gte.${encodeURIComponent(f.de)}` +
                    `&date_debut=lte.${encodeURIComponent(f.a)}` +
                    "&select=id,uid,titre,date_debut,pro_profile_id,animal_id,pension_passage&limit=200");
            } catch (e) {
                console.error(`sendAgendaRappels (${f.champ}):`, e.message);
                continue;
            }
            for (const e of evts) {
                try {
                    // Marqué d'abord : jamais deux fois le même rappel.
                    await supabasePatch("agenda_events", e.id, {[f.champ]: true,
                        ...(f.champ === "rappel_30min_envoye" ? {rappel_veille_envoye: true} : {})});
                    const titre = f.titre(e);
                    const corps = f.corps(e);
                    await supabaseInsert("notifications", [{
                        uid: e.uid, type: "pension_rappel_passage", title: titre, body: corps,
                        data: {agenda_event_id: e.id, passage: e.pension_passage || null,
                            animalId: e.animal_id || null},
                        read: false,
                        ...(e.pro_profile_id ? {profile_id: e.pro_profile_id} : {}),
                    }]);
                    await sendPush(e.uid, titre, corps,
                        {type: "pension_rappel_passage", agenda_event_id: e.id},
                        {profileId: e.pro_profile_id || null});
                    envoyes++;
                } catch (err) {
                    console.error(`sendAgendaRappels ${e.id}:`, err.message);
                }
            }
        }
        console.log(`sendAgendaRappels: ${envoyes} rappel(s)`);
        return null;
    });

/** Date + heure de Paris (« 2026-12-04 », « 16:20 ») → instant réel (UTC). */
function heureParis(jour, heure) {
    const [y, m, d] = jour.split("-").map(Number);
    const [hh, mm] = heure.split(":").map(Number);
    const brut = Date.UTC(y, m - 1, d, hh, mm || 0);
    const ecart = (ms) => new Date(new Date(ms).toLocaleString("en-US", {timeZone: "Europe/Paris"})).getTime() -
        new Date(new Date(ms).toLocaleString("en-US", {timeZone: "UTC"})).getTime();
    return new Date(brut - ecart(brut));
}
exports.heureParis = heureParis;

/**
 * Rappels des tâches de l'agenda à heure fixe (taches_elevage avec « heure »,
 * dont les RDV vétérinaires saisis dans l'agenda) : la veille (24 h avant) et
 * 1 h avant — au propriétaire de la tâche (son profil) et aux personnes à qui
 * elle est attribuée. Indicateurs rappel_veille_envoye / rappel_1h_envoye
 * (migration_taches_rappels.sql) : jamais deux fois. Toutes les 5 minutes.
 */
exports.sendTachesRappels = functions
    .region("europe-west1")
    .pubsub.schedule("every 5 minutes")
    .timeZone("Europe/Paris")
    .onRun(async () => {
        const now = Date.now();
        const jourParis = (ms) => new Date(ms).toLocaleDateString("en-CA", {timeZone: "Europe/Paris"});
        let taches = [];
        try {
            taches = await supabaseGet("taches_elevage?heure=not.is.null&statut=neq.fait" +
                `&date=gte.${jourParis(now)}&date=lte.${jourParis(now + 26 * 3600 * 1000)}` +
                "&or=(rappel_veille_envoye.eq.false,rappel_1h_envoye.eq.false)" +
                "&select=id,titre,date,heure,animal_nom,uid_eleveur,eleveur_profile_id,profile_id," +
                "assigne_a,assigne_profile_id,assignes_a,rdv_veto_cabinet,rdv_veto_motif," +
                "rappel_veille_envoye,rappel_1h_envoye&limit=500");
        } catch (e) {
            console.error("sendTachesRappels:", e.message);
            return null;
        }
        let envoyes = 0;
        for (const t of taches) {
            const debut = heureParis(String(t.date).slice(0, 10), String(t.heure).slice(0, 5)).getTime();
            const reste = debut - now;
            if (reste < 0) continue;
            let champs = null;
            let quand = "";
            const hm = String(t.heure).slice(0, 5).replace(":", " h ");
            if (!t.rappel_1h_envoye && reste <= 65 * 60 * 1000) {
                // 1 h avant (la veille n'a plus de sens : marquée aussi).
                champs = {rappel_1h_envoye: true, rappel_veille_envoye: true};
                quand = reste >= 35 * 60 * 1000 ? `dans 1 heure, à ${hm}` : `à ${hm}`;
            } else if (!t.rappel_veille_envoye && reste > 65 * 60 * 1000 && reste <= 24 * 3600 * 1000) {
                champs = {rappel_veille_envoye: true};
                quand = jourParis(debut) === jourParis(now) ? `aujourd'hui à ${hm}` : `demain à ${hm}`;
            }
            if (!champs) continue;
            const veto = !!t.rdv_veto_cabinet;
            const titre = veto ? `RDV vétérinaire — ${t.rdv_veto_cabinet}` : (t.titre || "Tâche");
            const corps = [veto ? (t.rdv_veto_motif || t.titre || "") : "", t.animal_nom || ""]
                .filter(Boolean).join(" — ");
            const texte = `${corps ? `${corps} : ` : ""}${quand}.`;
            // Destinataires : propriétaire (son profil) + personnes attribuées.
            const dest = new Map();
            const ajout = (uid, pid) => {
                if (uid) dest.set(`${uid}|${pid || ""}`, {uid, pid: pid || null});
            };
            ajout(t.uid_eleveur, t.eleveur_profile_id || t.profile_id);
            ajout(t.assigne_a, t.assigne_profile_id);
            for (const u of (t.assignes_a || [])) {
                if (![...dest.values()].some((d) => d.uid === u)) ajout(u, null);
            }
            try {
                // Marqué d'abord : jamais deux fois le même rappel.
                await supabasePatch("taches_elevage", t.id, champs);
                for (const d of dest.values()) {
                    await supabaseInsert("notifications", [{
                        uid: d.uid, type: "tache_rappel", title: titre, body: texte, read: false,
                        data: {tache_id: t.id, date: t.date, rdv_veto: veto},
                        ...(d.pid ? {profile_id: d.pid} : {}),
                    }]);
                    await sendPush(d.uid, titre, texte, {type: "tache_rappel", tache_id: String(t.id)},
                        {profileId: d.pid});
                    envoyes++;
                }
            } catch (err) {
                console.error(`sendTachesRappels ${t.id}:`, err.message);
            }
        }
        console.log(`sendTachesRappels: ${envoyes} rappel(s)`);
        return null;
    });

/** Appel d'une fonction SQL (RPC) Supabase avec la clé service. */
function supabaseRpc(fn, params) {
    return new Promise((resolve, reject) => {
        const body = JSON.stringify(params || {});
        const req = https.request({
            hostname: new URL(SUPABASE_URL).hostname,
            path: `/rest/v1/rpc/${fn}`,
            method: "POST",
            headers: {"Content-Type": "application/json", "Content-Length": Buffer.byteLength(body),
                ...SUPABASE_AUTH_HEADERS},
        }, (res) => {
            let data = "";
            res.on("data", (d) => data += d);
            res.on("end", () => {
                if (res.statusCode >= 200 && res.statusCode < 300) resolve(data ? JSON.parse(data) : null);
                else reject(new Error(`rpc ${fn}: ${res.statusCode} ${data.slice(0, 200)}`));
            });
        });
        req.on("error", reject);
        req.write(body);
        req.end();
    });
}

/**
 * Créneaux des pros « sans fin » : chaque nuit, toutes les semaines types
 * actives sont prolongées pour garder 12 mois de créneaux d'avance
 * (pm_creneaux_recurrences_etendre_tout, migration_creneaux_recurrence.sql).
 * Seules les dates au-delà de ce qui a déjà été généré sont ajoutées : un
 * créneau supprimé (congés) n'est jamais recréé.
 */
exports.etendreCreneauxRecurrents = functions
    .region("europe-west1")
    .pubsub.schedule("30 3 * * *")
    .timeZone("Europe/Paris")
    .onRun(async () => {
        try {
            const n = await supabaseRpc("pm_creneaux_recurrences_etendre_tout", {});
            console.log(`etendreCreneauxRecurrents: ${n} créneau(x) ajouté(s)`);
        } catch (e) {
            console.error("etendreCreneauxRecurrents:", e.message);
        }
        return null;
    });
