<?php
/**
 * JellyVideo : moments où l'image est noire dans un épisode (repères des
 * pauses publicitaires du Mode Télé).
 *
 *   GET noirs.php?id=<id Jellyfin>   en-tête X-Jellyfin-Token : <jeton>
 *   -> {"noirs": [408.2, 798.6], "sur": true}     (secondes)
 *
 * sur : aucun écran noir n'a pu échapper à l'analyse, le lecteur n'a pas à
 * surveiller l'image lui-même.
 *
 * L'adresse de Jellyfin vient de ../serveur.txt, jamais de la demande. Le
 * jeton doit donner accès à la vidéo. ffmpeg est celui de Jellyfin (ou celui
 * dont le chemin est écrit dans ffmpeg.txt, à côté de ce fichier).
 * Facultatif : sans ce fichier, le lecteur surveille l'image lui-même.
 */
declare(strict_types=1);
require __DIR__ . '/commun.php';
const VERSION_ANALYSE = 1;

/** Lance ffmpeg et rend les moments noirs (null : échec ou trop long). */
function analyser(string $ffmpeg, string $url, string $jeton, bool $complet, int $limite): ?array
{
    $cmd = [$ffmpeg, '-hide_banner', '-nostdin', '-nostats', '-threads', '2'];
    // Images clés seulement : l'épisode entier est parcouru en secondes.
    array_push($cmd, ...($complet ? ['-skip_loop_filter', 'all'] : ['-skip_frame', 'nokey']));
    array_push(
        $cmd,
        '-headers', "Authorization: MediaBrowser Token=\"$jeton\"\r\n",
        '-i', $url, '-map', '0:v:0', '-an', '-sn',
        '-vf', 'scale=64:36:flags=fast_bilinear,' . ($complet
            ? 'blackdetect=d=0.6:pix_th=0.05:pic_th=0.98'
            : 'blackframe=amount=98:threshold=26'),
        '-fps_mode', 'passthrough', '-f', 'null', '-'
    );
    $texte = lancerFfmpeg($cmd, $limite);
    if ($texte === null) return null;
    preg_match_all($complet ? '/black_start:([\d.]+)/' : '/blackframe.*? t:([\d.]+)/', $texte, $m);
    // Un même passage au noir donne plusieurs images : on garde la première.
    $noirs = [];
    $avant = -100.0;
    foreach (array_map('floatval', $m[1]) as $t) {
        if ($t - $avant > 8) $noirs[] = round($t, 2);
        $avant = $t;
    }
    return $noirs;
}

[$ffmpeg, $base, $id, $jeton, $item] = demande(['Episode']);
$fichier = __DIR__ . "/cache/$id.json";
$petite = ($item['Width'] ?? 9999) <= 1300;
if ($g = garde($fichier, VERSION_ANALYSE)) repondre(200, ['noirs' => $g['noirs'], 'sur' => $petite]);
$place = prendrePlace('place');
// Faite entre-temps par une autre demande ?
if ($g = garde($fichier, VERSION_ANALYSE)) repondre(200, ['noirs' => $g['noirs'], 'sur' => $petite]);

$url = "$base/Videos/$id/stream?static=true";
$noirs = analyser($ffmpeg, $url, $jeton, false, 120);
if ($noirs === null) repondre(500, ['erreur' => 'analyse']);

// Rien au milieu de l'épisode : les images clés sont peut-être trop espacées.
// Analyse complète, sauf en haute définition (trop longue).
$duree = ($item['RunTimeTicks'] ?? 0) / 1e7;
$milieu = array_filter($noirs, fn($t) => $t > $duree * 0.2 && $t < $duree * 0.88);
if (!$milieu && $petite) {
    $complet = analyser($ffmpeg, $url, $jeton, true, 200);
    $noirs = $complet ?? $noirs;
    $petite = $complet !== null;
}
@file_put_contents($fichier, json_encode(['v' => VERSION_ANALYSE, 'noirs' => $noirs]), LOCK_EX);
repondre(200, ['noirs' => $noirs, 'sur' => $petite]);
