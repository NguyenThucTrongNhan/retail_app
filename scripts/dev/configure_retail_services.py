"""Write ignored per-machine service config from provisioned Keycloak metadata."""
import json
from pathlib import Path
root = Path(__file__).resolve().parents[2]
local = json.loads((root / '.local/retail-dev.json').read_text(encoding='utf-8'))
(root / 'backend/.env.local').write_text(
    'PORT=18080\nHOST=127.0.0.1\nKEYCLOAK_URL=' + local['keycloak_url'] + '\n', encoding='utf-8')
(root / 'auth_service/.env.local').write_text(
    'PORT=18082\nHOST=127.0.0.1\nKEYCLOAK_URL=' + local['keycloak_url'] + '\n'
    + 'KEYCLOAK_CLIENT_ID=' + local['client_id'] + '\n'
    + 'KEYCLOAK_CLIENT_SECRET=' + local['client_secret'] + '\n', encoding='utf-8')
print('Local retail service settings saved (client secret omitted).')
