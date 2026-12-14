#!/usr/bin/env python3
"""Publie une mise à jour automatique d'ETIKPRO.

1. flutter build apk --release --split-per-abi -P force-version-code-ignoring-abi=true
2. python3 tools/publier_maj.py ../etikpro-licences "Notes de version" [--obligatoire]
3. git add / commit / push dans etikpro-licences

Copie les APK (arm64-v8a, armeabi-v7a) dans etikpro-licences/maj/ et écrit maj/update.json.
Les APK DOIVENT être signés avec la clé définitive (android/app/etikpro-release.jks,
mots de passe dans android/key.properties) : sinon Android refuse la mise à jour.
"""
import hashlib, json, re, shutil, sys, pathlib

root = pathlib.Path(__file__).resolve().parent.parent
dest = pathlib.Path(sys.argv[1]).resolve() / 'maj'
notes = sys.argv[2] if len(sys.argv) > 2 else ''
mandatory = '--obligatoire' in sys.argv
m = re.search(r'^version:\s*([\d.]+)\+(\d+)', (root / 'pubspec.yaml').read_text(), re.M)
version, build = m.group(1), int(m.group(2))
base = 'https://raw.githubusercontent.com/omzakrevo/etikpro-licences/main/maj/'
dest.mkdir(exist_ok=True)
for old in dest.glob('ETIKPRO-*.apk'):
    old.unlink()
apk, sums = {}, {}
for abi in ['arm64-v8a', 'armeabi-v7a']:
    src = root / f'build/app/outputs/flutter-apk/app-{abi}-release.apk'
    name = f'ETIKPRO-{version}-{abi}.apk'
    shutil.copy(src, dest / name)
    apk[abi] = base + name
    sums[abi] = hashlib.sha256(src.read_bytes()).hexdigest()
apk['universel'] = apk['armeabi-v7a']
sums['universel'] = sums['armeabi-v7a']
(dest / 'update.json').write_text(json.dumps({
    'version': version, 'build': build, 'notes': notes, 'obligatoire': mandatory,
    'apk': apk, 'sha256': sums,
}, ensure_ascii=False, indent=2) + '\n')
print(f'ETIKPRO {version} (build {build}) prêt dans {dest}')
