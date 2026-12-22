<?php
/**
 * JellyVideo : force du son d'une vidéo (option « Égaliser le volume »).
 *
 *   GET volume.php?id=<id Jellyfin>   en-tête X-Jellyfin-Token : <jeton>
 *   -> {"lufs": -24.5, "crete": -6.1}
 *
 * lufs : force moyenne ressentie (norme EBU R128) ; crete : son le plus fort
 * (dB, 0 = maximum). Mesurés sur six extraits de 20 secondes répartis dans
 * la vidéo, ou sur la vidéo entière si elle est courte.
 */
declare(strict_types=1);
require __DIR__ . '/commun.php';
const VERSION_VOLUME = 1;

[$ffmpeg, $base, $id, $jeton, $item] = demande(['Episode', 'Movie', 'Video', 'MusicVideo']);
$fichier = __DIR__ . "/cache/$id.son.json";
function rendre(array $g): never
{
    repondre(200, ['lufs' => $g['lufs'], 'crete' => $g['crete']]);
}
if ($g = garde($fichier, VERSION_VOLUME)) rendre($g);
$place = prendrePlace('son');
if ($g = garde($fichier, VERSION_VOLUME)) rendre($g);

$duree = ($item['RunTimeTicks'] ?? 0) / 1e7;
$extraits = $duree > 180 ? array_map(fn($k) => $duree * (0.08 + 0.15 * $k), range(0, 5)) : [0];
$cmd = [$ffmpeg, '-hide_banner', '-nostdin', '-nostats'];
$filtre = '';
foreach ($extraits as $k => $t) {
    array_push($cmd, '-headers', "Authorization: MediaBrowser Token=\"$jeton\"\r\n", '-vn', '-sn');
    if ($t > 0) array_push($cmd, '-ss', sprintf('%.1F', $t));
    array_push($cmd, '-t', $t > 0 ? '20' : '180', '-i', "$base/Videos/$id/stream?static=true");
    // En stéréo, comme ce que l'on entend.
    $filtre .= "[$k:a:0]aformat=sample_rates=48000:channel_layouts=stereo[a$k];";
}
$filtre .= implode('', array_map(fn($k) => "[a$k]", array_keys($extraits)))
    . 'concat=n=' . count($extraits) . ':v=0:a=1,ebur128=framelog=quiet:peak=sample[s]';
array_push($cmd, '-filter_complex', $filtre, '-map', '[s]', '-f', 'null', '-');
$texte = lancerFfmpeg($cmd, 90);
if (
    $texte === null
    || !preg_match_all('/\bI:\s+(-?[\d.]+) LUFS/', $texte, $i)
    || !preg_match_all('/Peak:\s+(-?[\d.]+) dBFS/', $texte, $c)
) repondre(500, ['erreur' => 'mesure']);
$g = ['v' => VERSION_VOLUME, 'lufs' => (float) end($i[1]), 'crete' => (float) end($c[1])];
@file_put_contents($fichier, json_encode($g), LOCK_EX);
rendre($g);
