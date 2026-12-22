<?php
/**
 * JellyVideo : moments où l'image est noire dans un épisode (repères des
 * pauses publicitaires du Mode Télé).
 *
 *   GET noirs.php?id=<id Jellyfin>   en-tête X-Jellyfin-Token : <jeton>
 *   -> {"noirs": [408.2, 798.6]}     (secondes)
 *
 * L'adresse de Jellyfin vient de ../serveur.txt, jamais de la demande. Le
 * jeton doit donner accès à la vidéo. ffmpeg est celui de Jellyfin (ou celui
 * dont le chemin est écrit dans ffmpeg.txt, à côté de ce fichier).
 * Facultatif : sans ce fichier, le lecteur surveille l'image lui-même.
 */
declare(strict_types=1);
const VERSION_ANALYSE = 1;

function repondre(int $code, array $donnees): never
{
    http_response_code($code);
    header('Content-Type: application/json; charset=utf-8');
    header('Cache-Control: no-store');
    echo json_encode($donnees);
    exit;
}

function adresseJellyfin(): ?string
{
    foreach (@file(__DIR__ . '/../serveur.txt') ?: [] as $ligne) {
        $ligne = trim($ligne, " \t\r\n\0\x0B\u{FEFF}");
        if ($ligne === '' || $ligne[0] === '#') continue;
        return preg_match('~^https?://[^\s"]+$~i', $ligne) ? rtrim($ligne, '/') : null;
    }
    return null;
}

function cheminFfmpeg(): ?string
{
    $choix = [
        trim((string) @file_get_contents(__DIR__ . '/ffmpeg.txt')),
        'C:\Program Files\Jellyfin\Server\ffmpeg.exe',
        '/usr/lib/jellyfin-ffmpeg/ffmpeg',
        '/usr/bin/ffmpeg',
    ];
    foreach ($choix as $c) {
        if ($c !== '' && is_file($c)) return $c;
    }
    return null;
}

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
    $sortie = tempnam(sys_get_temp_dir(), 'jvn');
    $p = proc_open(
        $cmd,
        [['file', PHP_OS_FAMILY === 'Windows' ? 'NUL' : '/dev/null', 'r'], ['file', $sortie, 'a'], ['file', $sortie, 'a']],
        $tuyaux,
        null,
        null,
        ['bypass_shell' => true]
    );
    if (!$p) return null;
    $debut = microtime(true);
    while (($etat = proc_get_status($p))['running']) {
        if (microtime(true) - $debut > $limite) {
            proc_terminate($p);
            break;
        }
        usleep(100000);
    }
    proc_close($p);
    $texte = (string) file_get_contents($sortie);
    @unlink($sortie);
    if ($etat['running'] || $etat['exitcode'] !== 0) return null;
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

$id = strtolower(str_replace('-', '', (string) ($_GET['id'] ?? '')));
$jeton = (string) ($_SERVER['HTTP_X_JELLYFIN_TOKEN'] ?? '');
if (!preg_match('/^[0-9a-f]{32}$/', $id)) repondre(400, ['erreur' => 'id']);
if (!preg_match('/^[0-9A-Za-z]{16,128}$/', $jeton)) repondre(401, ['erreur' => 'jeton']);
$base = adresseJellyfin();
$ffmpeg = cheminFfmpeg();
if ($base === null || $ffmpeg === null) repondre(501, ['erreur' => 'non configuré']);

// Le jeton donne-t-il accès à cette vidéo ?
$infos = @file_get_contents("$base/Items/$id", false, stream_context_create(['http' => [
    'header' => "Authorization: MediaBrowser Token=\"$jeton\"",
    'timeout' => 10,
]]));
$item = $infos === false ? null : json_decode($infos, true);
if (!is_array($item) || ($item['Type'] ?? '') !== 'Episode') repondre(403, ['erreur' => 'accès']);

$fichier = __DIR__ . "/cache/$id.json";
function garde(string $fichier): ?array
{
    $g = json_decode((string) @file_get_contents($fichier), true);
    return is_array($g) && ($g['v'] ?? 0) === VERSION_ANALYSE ? $g['noirs'] : null;
}
if (($n = garde($fichier)) !== null) repondre(200, ['noirs' => $n]);

// Deux analyses à la fois au plus, pour ne pas ralentir le serveur.
ignore_user_abort(true);
set_time_limit(400);
$place = null;
for ($i = 0; $i < 120 && !$place; $i++) {
    foreach ([1, 2] as $k) {
        $f = fopen(__DIR__ . "/cache/place$k.lock", 'c');
        if ($f && flock($f, LOCK_EX | LOCK_NB)) {
            $place = $f;
            break;
        }
    }
    if (!$place) usleep(500000);
}
if (!$place) repondre(503, ['erreur' => 'occupé']);
// Faite entre-temps par une autre demande ?
if (($n = garde($fichier)) !== null) repondre(200, ['noirs' => $n]);

$url = "$base/Videos/$id/stream?static=true";
$noirs = analyser($ffmpeg, $url, $jeton, false, 120);
if ($noirs === null) repondre(500, ['erreur' => 'analyse']);

// Rien au milieu de l'épisode : les images clés sont peut-être trop espacées.
// Analyse complète, sauf en haute définition (trop longue).
$duree = ($item['RunTimeTicks'] ?? 0) / 1e7;
$milieu = array_filter($noirs, fn($t) => $t > $duree * 0.2 && $t < $duree * 0.88);
if (!$milieu && ($item['Width'] ?? 9999) <= 1300) {
    $noirs = analyser($ffmpeg, $url, $jeton, true, 200) ?? $noirs;
}
@file_put_contents($fichier, json_encode(['v' => VERSION_ANALYSE, 'noirs' => $noirs]), LOCK_EX);
repondre(200, ['noirs' => $noirs]);
