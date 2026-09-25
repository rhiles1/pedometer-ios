#!/usr/bin/env python3
"""Direct Auth/PostgREST/Storage tests. Synthetic fixtures; hard-locked to local Supabase."""
import json, subprocess, urllib.request, urllib.error, uuid, os
from urllib.parse import urlparse

config = json.loads(subprocess.check_output(['supabase', 'status', '-o', 'json'], stderr=subprocess.DEVNULL))
base = config['API_URL']
assert urlparse(base).hostname in ('127.0.0.1', 'localhost'), 'Never send fixtures to a hosted backend'
anon, service = config['ANON_KEY'], config['SERVICE_ROLE_KEY']
users, passed = [], []

def request(path, token=None, body=None, method=None, expected=(200,201,204), key=None, content_type='application/json'):
    data = body if isinstance(body,bytes) else json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(base+path, data=data, method=method or ('POST' if body is not None else 'GET'), headers={
        'apikey': key or anon, 'Authorization': 'Bearer '+(token or anon), 'Content-Type':content_type})
    try:
        with urllib.request.urlopen(req) as response: status, raw = response.status,response.read()
    except urllib.error.HTTPError as error: status,raw = error.code,error.read()
    assert status in expected, f'{method or "request"} {path.split("?")[0]} returned {status}: {raw[:200]!r}'
    try: return json.loads(raw) if raw else None
    except ValueError: return raw

def rpc(name, token, params=None, expected=(200,204)):
    return request('/rest/v1/rpc/'+name,token,params or {},expected=expected)
def check(name, condition=True):
    assert condition, name
    passed.append(name)
    print('PASS',name)
def account(label):
    password=uuid.uuid4().hex+'aA!9'
    email=f'pedometer-test-{label}-{uuid.uuid4().hex}@example.invalid'
    user=request('/auth/v1/admin/users',service,{'email':email,'password':password,'email_confirm':True},key=service)
    users.append(user['id'])
    result=request('/auth/v1/token?grant_type=password',body={'email':email,'password':password})
    token=result['access_token']
    rpc('setup_profile',token,{'p_name':'TEST '+label,'p_timezone':'America/New_York','p_goal':8000,'p_consent':'2026-09-24'})
    return user['id'],token

try:
    aid,a=account('Alice'); bid,b=account('Bob'); cid,c=account('Unrelated')
    request('/rest/v1/profiles',expected=(401,403))
    check('anonymous profiles denied')
    check('unrelated profiles isolated',len(request('/rest/v1/profiles',c)) == 1)
    request('/rest/v1/profiles',a,{'id':bid,'display_name':'attack'},expected=(401,403))
    check('direct profile write denied')
    gid=rpc('create_group',a,{'p_name':'TEST Walkers','p_consent':'2026-09-24'})
    code=rpc('create_or_rotate_invite',a,{'p_group_id':gid})
    preview=rpc('preview_invite',b,{'p_code':code})
    check('invite preview exposes only group metadata',set(preview)=={'id','name','timezone'})
    joined=rpc('join_group',b,{'p_code':code,'p_consent':'2026-09-24'})
    repeat=rpc('join_group',b,{'p_code':code,'p_consent':'2026-09-24'})
    check('duplicate invite redemption is idempotent',joined==repeat)
    check('two accounts share one group',len(rpc('get_group_members',a,{'p_group_id':gid}))==2)
    rpc('get_group_members',c,{'p_group_id':gid},expected=(400,401,403))
    check('unrelated member read denied')
    check('private goal settings never shared',len(request('/rest/v1/user_settings',b))==1)
    check('current peers can read shared profiles',len(request('/rest/v1/profiles',b))==2)
    rpc('remove_member',b,{'p_group_id':gid,'p_member_id':joined['membership_id']},expected=(400,401,403))
    check('ordinary members cannot remove members')
    avatar_path=f'{aid}/{uuid.uuid4()}.jpg'
    request('/storage/v1/object/avatars/'+avatar_path,a,b'SYNTHETIC STORAGE AUTHORIZATION FIXTURE',content_type='image/jpeg')
    rpc('set_avatar',a,{'p_path':avatar_path})
    request('/storage/v1/object/authenticated/avatars/'+avatar_path,b)
    check('private avatar downloadable by current peer')
    request('/storage/v1/object/authenticated/avatars/'+avatar_path,c,expected=(400,401,403,404))
    request('/storage/v1/object/public/avatars/'+avatar_path,expected=(400,401,403,404))
    check('private avatar denied to unrelated and anonymous callers')
    request('/storage/v1/object/avatars/'+f'{aid}/{uuid.uuid4()}.jpg',b,b'fixture',content_type='image/jpeg',expected=(400,401,403))
    check('cannot upload into another account avatar folder')
    group_photo=f'{aid}/{uuid.uuid4()}.jpg'
    request('/storage/v1/object/avatars/'+group_photo,a,b'SYNTHETIC GROUP PHOTO',content_type='image/jpeg')
    rpc('set_group_photo',b,{'p_group_id':gid,'p_path':group_photo},expected=(400,401,403))
    rpc('set_group_photo',a,{'p_group_id':gid,'p_path':group_photo})
    check('only owner can attach group photo',next(x for x in rpc('get_my_groups_with_photos',b) if x['id']==gid)['photo_path']==group_photo)
    request('/storage/v1/object/authenticated/avatars/'+group_photo,b)
    request('/storage/v1/object/authenticated/avatars/'+group_photo,c,expected=(400,401,403,404))
    check('group photo is private to owner and current members')
    series=rpc('get_group_week_days',a,{'p_group_id':gid})
    check('weekly charts have seven missing slots per member',len(series)==14 and all(x['steps'] is None for x in series))
    rpc('get_group_week_days',c,{'p_group_id':gid},expected=(400,401,403))
    rpc('get_group_week_days',None,{'p_group_id':gid},expected=(401,403))
    check('weekly chart membership and anonymous access enforced')
    rpc('revoke_invite',a,{'p_group_id':gid})
    check('revoked invite fails', 'error' in rpc('preview_invite',c,{'p_code':code}))
    rpc('remove_member',a,{'p_group_id':gid,'p_member_id':joined['membership_id']})
    rpc('get_group_members',b,{'p_group_id':gid},expected=(400,401,403))
    check('removal revokes reads immediately')
    check('peer profile access revoked',len(request('/rest/v1/profiles',b))==1)
    request('/storage/v1/object/authenticated/avatars/'+avatar_path,b,expected=(400,401,403,404))
    check('avatar access revoked after membership removal')
    request('/storage/v1/object/authenticated/avatars/'+group_photo,b,expected=(400,401,403,404))
    rpc('get_group_week_days',b,{'p_group_id':gid},expected=(400,401,403))
    check('removal revokes group photo and chart access')
    rpc('set_avatar',a,{})
    check('optional null avatar removal accepted')
    request('/storage/v1/object/avatars',a,{'prefixes':[avatar_path]},method='DELETE')
    rpc('leave_group',a,{'p_group_id':gid},expected=(400,401,403))
    check('owner must delete group before leaving')
    for i in range(4): rpc('create_group',a,{'p_name':'TEST limit '+str(i),'p_consent':'2026-09-24'})
    rpc('create_group',a,{'p_name':'TEST over limit','p_consent':'2026-09-24'},expected=(400,401,403))
    check('five-group limit enforced')
    for i in range(31): invalid=rpc('preview_invite',c,{'p_code':'not-a-real-code'})
    check('failed invite attempts are durably rate limited','Too many' in invalid.get('error',''))
    # Optional sync suite is loaded only after that migration has been applied.
    extra=os.path.join(os.path.dirname(__file__),'test_sync_cases.py')
    if os.path.exists(extra): exec(compile(open(extra).read(),extra,'exec'))
    more=os.path.join(os.path.dirname(__file__),'test_hardening_cases.py')
    if os.path.exists(more): exec(compile(open(more).read(),more,'exec'))
finally:
    for user in users:
        request('/auth/v1/admin/users/'+user,service,method='DELETE',key=service)
print(f'{len(passed)} backend checks passed; disposable local auth accounts deleted.')
