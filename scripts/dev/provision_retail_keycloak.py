"""Provision a dedicated local retail realm through the Keycloak Admin API.

Only the selected realm is changed. Secrets are stored in ignored local output.
Reference: https://www.keycloak.org/docs-api/24.0.5/rest-api/index.html
"""
import argparse
import getpass
import json
import os
import re
from pathlib import Path
import urllib.error
import urllib.parse
import urllib.request


def provision(base, realm, admin_user, admin_password, username, password, output):
    parsed = urllib.parse.urlparse(base)
    if parsed.hostname not in ('localhost', '127.0.0.1', '::1'):
        raise ValueError('This development helper requires a loopback Keycloak URL')
    if realm in ('master', 'nplaw') or len(realm) > 50 or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_-]*', realm):
        raise ValueError('Use a dedicated retail development realm')
    base = base.rstrip('/')

    def request(method, endpoint, body=None, token=None, form=False, missing=False):
        headers = {}
        if token:
            headers['Authorization'] = 'Bearer ' + token
        data = None
        if body is not None:
            headers['Content-Type'] = 'application/x-www-form-urlencoded' if form else 'application/json'
            data = (urllib.parse.urlencode(body) if form else json.dumps(body)).encode()
        try:
            with urllib.request.urlopen(urllib.request.Request(base + endpoint, data=data,
                    headers=headers, method=method), timeout=15) as response:
                text = response.read().decode()
                return json.loads(text) if text else None
        except urllib.error.HTTPError as error:
            if missing and error.code == 404:
                return None
            # Never include request bodies, tokens, admin passwords, or secrets.
            raise RuntimeError(f'{method} {endpoint}: HTTP {error.code}') from None

    admin = request('POST', '/realms/master/protocol/openid-connect/token', {
        'client_id': 'admin-cli', 'grant_type': 'password',
        'username': admin_user, 'password': admin_password,
    }, form=True)['access_token']
    realm_path = '/admin/realms/' + urllib.parse.quote(realm, safe='')

    def api(method, suffix='', body=None, missing=False):
        return request(method, realm_path + suffix, body, admin, missing=missing)

    representation = api('GET', missing=True)
    if representation is None:
        request('POST', '/admin/realms', {
            'id': realm, 'realm': realm, 'displayName': 'Retail local development',
            'enabled': True, 'registrationAllowed': False,
            'resetPasswordAllowed': False, 'sslRequired': 'none',
        }, admin)
        representation = api('GET')
    if representation['id'] != realm:
        raise ValueError('Existing realm ID differs from its name; refusing to remap its tenants')
    if not representation.get('enabled'):
        raise ValueError('Existing realm is disabled; refusing to override it')

    for role in ('pos-staff', 'pos-manager'):
        if api('GET', '/roles/' + role, missing=True) is None:
            api('POST', '/roles', {'name': role})

    client_id = 'pos-auth-service'
    clients = api('GET', '/clients?clientId=' + client_id)
    if not clients:
        api('POST', '/clients', {
            'clientId': client_id, 'name': 'Retail local auth service',
            'protocol': 'openid-connect', 'enabled': True,
            'publicClient': False, 'clientAuthenticatorType': 'client-secret',
            'directAccessGrantsEnabled': True, 'standardFlowEnabled': False,
            'implicitFlowEnabled': False, 'serviceAccountsEnabled': False,
        })
        clients = api('GET', '/clients?clientId=' + client_id)
    client = api('GET', '/clients/' + clients[0]['id'])
    if client.get('publicClient') or not client.get('directAccessGrantsEnabled'):
        raise ValueError('Existing client has incompatible authentication settings')
    secret = api('GET', '/clients/' + client['id'] + '/client-secret')['value']

    users = api('GET', '/users?' + urllib.parse.urlencode({'username': username, 'exact': 'true'}))
    if not users:
        api('POST', '/users', {
            'username': username, 'enabled': True, 'firstName': 'Retail',
            'lastName': 'Demo', 'email': username + '@retail.local',
            'emailVerified': True, 'requiredActions': [],
            'credentials': [{'type': 'password', 'value': password, 'temporary': False}],
        })
        users = api('GET', '/users?' + urllib.parse.urlencode({'username': username, 'exact': 'true'}))
    user = users[0]
    # Only the explicitly requested demo account is reset on rerun.
    api('PUT', '/users/' + user['id'] + '/reset-password',
        {'type': 'password', 'value': password, 'temporary': False})
    api('POST', '/users/' + user['id'] + '/role-mappings/realm',
        [api('GET', '/roles/pos-staff')])
    tokens = request('POST', '/realms/' + realm + '/protocol/openid-connect/token', {
        'client_id': client_id, 'client_secret': secret, 'grant_type': 'password',
        'username': username, 'password': password, 'scope': 'openid',
    }, form=True)
    me = request('GET', '/realms/' + realm + '/protocol/openid-connect/userinfo',
        token=tokens['access_token'])
    if me['sub'] != user['id']:
        raise ValueError('Token subject did not match the created demo user')
    request('POST', '/realms/' + realm + '/protocol/openid-connect/logout', {
        'client_id': client_id, 'client_secret': secret,
        'refresh_token': tokens['refresh_token'],
    }, form=True)
    result = {
        'keycloak_url': base, 'realm': realm, 'tenant_id': representation['id'],
        'user_id': user['id'], 'username': username,
        'client_id': client_id, 'client_secret': secret,
    }
    output = Path(output)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(result, indent=2) + '\n', encoding='utf-8')
    if os.name != 'nt':
        output.chmod(0o600)
    print(json.dumps({k: result[k] for k in ('realm', 'tenant_id', 'user_id', 'username')}))
    print('Keycloak password login and userinfo: passed. Local client configuration saved.')
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--url', default='http://localhost:8090')
    parser.add_argument('--realm', default='retail')
    parser.add_argument('--admin-user', default=os.getenv('KEYCLOAK_ADMIN'))
    parser.add_argument('--username', default='demo_retail_acc')
    parser.add_argument('--output', default=str(Path(__file__).resolve().parents[2] / '.local/retail-dev.json'))
    args = parser.parse_args()
    if not args.admin_user:
        args.admin_user = input('Keycloak admin username: ')
    admin_password = os.getenv('KEYCLOAK_ADMIN_PASSWORD') or getpass.getpass('Keycloak admin password: ')
    password = os.getenv('RETAIL_DEMO_PASSWORD') or getpass.getpass('Retail demo password: ')
    provision(args.url, args.realm, args.admin_user, admin_password, args.username, password, args.output)


if __name__ == '__main__':
    try:
        main()
    except (ValueError, RuntimeError, urllib.error.URLError) as error:
        raise SystemExit(str(error))
