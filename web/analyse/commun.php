<?php
/**
 * Partie commune de noirs.php et volume.php : adresse de Jellyfin, accès,
 * ffmpeg, résultats gardés. Ne répond rien par lui-même.
 */
declare(strict_types=1);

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

/** Lance ffmpeg et rend son texte (null : échec ou trop long). */
function lancerFfmpeg(array $cmd, int $limite): ?string
{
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
    return $etat['running'] || $etat['exitcode'] !== 0 ? null : $texte;
}

/** Vérifie la demande : [ffmpeg, base, id, jeton, fiche de la vidéo]. */
function demande(array $types): array
{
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
    if (!is_array($item) || !in_array($item['Type'] ?? '', $types, true)) repondre(403, ['erreur' => 'accès']);
    return [$ffmpeg, $base, $id, $jeton, $item];
}

/** Résultat déjà gardé (null : à faire). */
function garde(string $fichier, int $version): ?array
{
    $g = json_decode((string) @file_get_contents($fichier), true);
    return is_array($g) && ($g['v'] ?? 0) === $version ? $g : null;
}

/**
 * Deux analyses de chaque sorte à la fois au plus, pour ne pas ralentir le
 * serveur. La place est rendue à la fin du programme.
 */
function prendrePlace(string $sorte)
{
    ignore_user_abort(true);
    set_time_limit(400);
    for ($i = 0; $i < 120; $i++) {
        foreach ([1, 2] as $k) {
            $f = fopen(__DIR__ . "/cache/$sorte$k.lock", 'c');
            if ($f && flock($f, LOCK_EX | LOCK_NB)) return $f;
        }
        usleep(500000);
    }
    repondre(503, ['erreur' => 'occupé']);
}
