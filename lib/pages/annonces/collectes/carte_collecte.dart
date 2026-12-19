// Carte publique d'une collecte (fil « Collectes & solidarité », profil
// public de l'association) et briques communes (puce de type, barre de
// progression, bouton de don HelloAsso, favoris, synchronisation).
// Miroir site : website/src/components/collectes/CarteCollecte.tsx.

import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:PetsMatch/config.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/pages/annonces/collectes/collecte_detail_page.dart';
import 'package:PetsMatch/utils/collectes.dart';
import 'package:PetsMatch/utils/site_api.dart';
import 'package:PetsMatch/widgets/dashboard/dashboard_kit.dart';

const kViolet = Color(0xFF6D3FC8);
const kVioletClair = Color(0xFFF1ECFB);
const kVertCollecte = Color(0xFF2F7D3A);
const kVertCollecteClair = Color(0xFFEAF5EC);

/// Favoris des collectes (table collectes_favoris).
class FavorisCollectes {
  static Future<Set<String>> charger() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return {};
    try {
      final rows = await Supabase.instance.client.from('collectes_favoris').select('collecte_id').eq('user_uid', uid);
      return {for (final r in rows as List) (r['collecte_id'] ?? '').toString()};
    } catch (_) {
      return {};
    }
  }

  /// true si la collecte est désormais en favori.
  static Future<bool> basculer(String id, bool etait) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return etait;
    final supa = Supabase.instance.client;
    try {
      if (etait) {
        await supa.from('collectes_favoris').delete().eq('user_uid', uid).eq('collecte_id', id);
      } else {
        await supa.from('collectes_favoris').insert({
          'user_uid': uid, 'collecte_id': id,
          if (User_Info.activeProfileId.isNotEmpty) 'profile_id': User_Info.activeProfileId,
        });
      }
      return !etait;
    } catch (_) {
      return etait;
    }
  }
}

/// Montant HelloAsso actualisé par le serveur (limité dans le temps).
/// Renvoie true si la collecte a été mise à jour.
Future<bool> synchroniserCollecte(String id) async {
  try {
    final r = await http.post(Uri.parse('$kSiteBaseUrl/api/collectes/helloasso'),
        headers: await siteApiHeaders(), body: jsonEncode({'action': 'synchroniser', 'collecteId': id}));
    if (r.statusCode != 200) return false;
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return j['recent'] != true;
  } catch (_) {
    return false;
  }
}

Future<void> ouvrirHelloAsso(String url) =>
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

class PuceTypeCollecte extends StatelessWidget {
  final String type;
  const PuceTypeCollecte(this.type, {super.key});

  @override
  Widget build(BuildContext context) {
    final f = type == 'financiere';
    return DashPuce(libelleTypeCollecte(type),
        fg: f ? const Color(0xFF9F1239) : kVertCollecte,
        bg: f ? const Color(0xFFFFE4E6) : kVertCollecteClair,
        icon: f ? Icons.euro_rounded : Icons.inventory_2_outlined);
  }
}

/// Barre de progression : part reçue pleine, part promise en clair (0–1).
class BarreCollecte extends StatelessWidget {
  final double recu;
  final double promis;
  final Color couleur;
  const BarreCollecte({super.key, required this.recu, this.promis = 0, required this.couleur});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          height: 8,
          child: LayoutBuilder(builder: (_, c) => Stack(children: [
            Container(color: const Color(0xFFECEEF0)),
            Container(width: c.maxWidth * (recu + promis).clamp(0, 1), color: couleur.withValues(alpha: 0.33)),
            Container(width: c.maxWidth * recu.clamp(0, 1), color: couleur),
          ])),
        ),
      );
}

class BoutonDonHelloAsso extends StatelessWidget {
  final String url;
  const BoutonDonHelloAsso(this.url, {super.key});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: () => ouvrirHelloAsso(url),
          style: ElevatedButton.styleFrom(
            backgroundColor: kViolet, foregroundColor: Colors.white, elevation: 0,
            minimumSize: const Size(0, 46),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: const Text('Faire un don sur HelloAsso',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
        ),
      );
}

class CarteCollecte extends StatelessWidget {
  final Map<String, dynamic> c;
  final bool? favori;
  final VoidCallback? onFavori;
  /// Rappelé au retour de la fiche (participation, favori…).
  final VoidCallback? onRetour;
  const CarteCollecte({super.key, required this.c, this.favori, this.onFavori, this.onRetour});

  Future<void> _ouvrir(BuildContext context, {bool participer = false}) async {
    await Navigator.push(context, MaterialPageRoute(
        builder: (_) => CollecteDetailPage(collecteId: c['id'].toString(), participer: participer)));
    onRetour?.call();
  }

  @override
  Widget build(BuildContext context) {
    final photos = List<String>.from(c['photos'] ?? const []);
    final type = (c['type_collecte'] ?? '').toString();
    final enCours = estEnCours(c);
    final jauge = jaugeFinanciere(c);
    final besoins = besoinsTries(c);
    final asso = (c['nom_association'] ?? '').toString();
    final ville = (c['ville'] ?? '').toString();
    final description = (c['description'] ?? '').toString();
    final helloasso = (c['helloasso_url'] ?? '').toString();

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
          border: Border.all(color: kDashBorder), boxShadow: kDashOmbre),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Stack(children: [
          InkWell(
            onTap: () => _ouvrir(context),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: photos.isNotEmpty
                  ? CachedNetworkImage(imageUrl: photos.first, fit: BoxFit.cover,
                      errorWidget: (_, __, ___) => _vide())
                  : _vide(),
            ),
          ),
          if (onFavori != null)
            Positioned(
              top: 10, right: 10,
              child: Material(
                color: Colors.white, shape: const CircleBorder(), elevation: 1,
                child: IconButton(
                  tooltip: favori == true ? 'Retirer des favoris' : 'Ajouter aux favoris',
                  onPressed: onFavori,
                  icon: Icon(favori == true ? Icons.favorite : Icons.favorite_border,
                      color: favori == true ? const Color(0xFFE11D48) : kDashInk),
                ),
              ),
            ),
        ]),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 6, runSpacing: 6, children: [
              PuceTypeCollecte(type),
              if (!enCours) DashPuce(libelleStatutCollecte(c), fg: const Color(0xFF6B7280), bg: const Color(0xFFF3F4F6)),
            ]),
            const SizedBox(height: 8),
            InkWell(
              onTap: () => _ouvrir(context),
              child: Text((c['titre'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 17, fontWeight: FontWeight.w700, color: kDashInk, height: 1.25)),
            ),
            if (asso.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text.rich(TextSpan(children: [
                TextSpan(text: asso, style: const TextStyle(fontWeight: FontWeight.w700, color: kDashTeal)),
                if (ville.isNotEmpty) TextSpan(text: ' · $ville', style: const TextStyle(color: kDashMuted)),
              ]), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Galey', fontSize: 13.5)),
            ],
            if (description.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(description, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 13.5, color: Color(0xFF4B5563), height: 1.35)),
            ],
            const SizedBox(height: 12),
            if (type == 'financiere') ...[
              if (jauge != null) ...[
                Row(children: [
                  Expanded(child: Text.rich(TextSpan(children: [
                    TextSpan(text: euros(jauge.collecte), style: const TextStyle(fontWeight: FontWeight.w700, color: kDashInk)),
                    TextSpan(text: ' sur ${euros(jauge.objectif)}', style: const TextStyle(color: kDashMuted)),
                  ]), style: const TextStyle(fontFamily: 'Galey', fontSize: 15))),
                  Text('${jauge.pourcentage} %', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, color: kViolet)),
                ]),
                const SizedBox(height: 6),
                BarreCollecte(recu: jauge.pourcentage / 100, couleur: kViolet),
                const SizedBox(height: 12),
              ] else if (c['objectif_montant'] != null) ...[
                Text('Objectif : ${euros(c['objectif_montant'])}',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600, color: kDashInk)),
                const SizedBox(height: 12),
              ],
              if (enCours && helloasso.isNotEmpty) BoutonDonHelloAsso(helloasso),
            ] else ...[
              for (final b in besoins.take(3)) _ligneBesoin(b),
              if (besoins.length > 3)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('et ${besoins.length - 3} autre${besoins.length - 3 > 1 ? 's' : ''} besoin${besoins.length - 3 > 1 ? 's' : ''}',
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: kDashMuted)),
                ),
              if (enCours) ...[
                const SizedBox(height: 4),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => _ouvrir(context, participer: true),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: kVertCollecteClair, foregroundColor: kVertCollecte,
                      side: const BorderSide(color: Color(0xFFCFE6D4)), minimumSize: const Size(0, 46),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                    icon: const Icon(Icons.check_circle_outline, size: 18),
                    label: const Text('Je participe', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
                  ),
                ),
              ],
            ],
          ]),
        ),
      ]),
    );
  }

  Widget _ligneBesoin(Map<String, dynamic> b) {
    final (recu, promis) = progressionBesoin(b);
    final unite = (b['unite'] ?? '').toString().trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(children: [
        Expanded(flex: 5, child: Text('${b['designation']}${unite.isNotEmpty ? ' ($unite)' : ''}',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontFamily: 'Galey', fontSize: 13.5, color: kDashInk))),
        const SizedBox(width: 8),
        Expanded(flex: 3, child: BarreCollecte(recu: recu, promis: promis, couleur: kVertCollecte)),
        const SizedBox(width: 8),
        Text('${nombreCollecte(b['quantite_recue'])} / ${nombreCollecte(b['quantite_recherchee'])}',
            style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Color(0xFF4B5563))),
      ]),
    );
  }

  Widget _vide() => Container(
        color: kVioletClair,
        child: const Center(child: Icon(Icons.volunteer_activism_outlined, color: kViolet, size: 44)),
      );
}
