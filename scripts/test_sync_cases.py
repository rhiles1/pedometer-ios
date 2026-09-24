# Executed in test_backend.py's local-only fixture context.
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo

def server_date(value):
    # Python 3.9's fromisoformat rejects valid 1/2/4/5-digit fractions from Postgres.
    pattern = '%Y-%m-%dT%H:%M:%S' + ('.%f' if '.' in value else '') + '%z'
    return datetime.strptime(value, pattern)

assert server_date('2026-09-24T22:47:47.77+00:00').microsecond == 770000
assert server_date('2026-09-24T22:47:47+00:00').microsecond == 0
code=rpc('create_or_rotate_invite',a,{'p_group_id':gid})
bmember=rpc('join_group',b,{'p_code':code,'p_consent':'2026-09-24'})['membership_id']
did,d=account('Tie'); eid,e=account('Unsynced')
dmember=rpc('join_group',d,{'p_code':code,'p_consent':'2026-09-24'})['membership_id']
rpc('join_group',e,{'p_code':code,'p_consent':'2026-09-24'})
g=next(g for g in rpc('get_my_groups',a) if g['id']==gid)
amember=g['membership_id']

def source(token,replace=False,installation=None,proof=None):
    installation=installation or str(uuid.uuid4()); proof=proof or uuid.uuid4().hex+uuid.uuid4().hex
    result=rpc('register_primary_source',token,{'p_installation_id':installation,'p_device_token':proof,'p_replace':replace})
    return result,proof,installation
asrc,ap,ai=source(a); bsrc,bp,bi=source(b); dsrc,dp,di=source(d)
check('second phone is read-only',source(a)[0]['can_upload'] is False)
check('same phone registration idempotent',source(a,installation=ai,proof=ap)[0]['source_id']==asrc['source_id'])

def snapshot(member,steps,revision=1):
    now=datetime.now(timezone.utc); local=now.astimezone(ZoneInfo(g['timezone']))
    midnight=local.replace(hour=0,minute=0,second=0,microsecond=0)
    end=(midnight+timedelta(days=1)).astimezone(timezone.utc)
    start=max(midnight.astimezone(timezone.utc),server_date(g['created_at']))
    return {'membership_id':member,'day':local.date().isoformat(),'interval_start':start.isoformat(timespec='milliseconds'),
        'interval_end':end.isoformat(timespec='milliseconds'),'measured_through':now.isoformat(timespec='milliseconds'),'queried_at':now.isoformat(timespec='milliseconds'),
        'steps':steps,'revision':revision,'coverage':'partial'}
def upload(token,src,proof,payload,expected=(200,204)):
    return rpc('upsert_group_step_snapshots',token,{'p_source_id':src['source_id'],'p_device_token':proof,'p_batch':[payload]},expected=expected)
def board(token=a,period='today'):
    return rpc('get_group_leaderboard',token,{'p_group_id':gid,'p_period':period})
apayload=snapshot(amember,500)
first=upload(a,asrc,ap,apayload)
replay=upload(a,asrc,ap,apayload)
check('identical replay preserves acknowledgment and freshness',first==replay)
older=dict(apayload,steps=99999,revision=1)
upload(a,asrc,ap,older)
check('same revision cannot overwrite',next(r for r in board() if r['user_id']==aid)['steps']==500)
upload(a,asrc,'0'*64,apayload,expected=(400,401,403))
check('source UUID without device proof rejected')
upload(b,bsrc,bp,snapshot(amember,99999),expected=(400,401,403))
check('cannot write another member steps')
upload(b,bsrc,bp,snapshot(bmember,500))
upload(d,dsrc,dp,snapshot(dmember,100))
rows=board()
check('raw-step competition ties 1,1,3', [r['rank'] for r in rows[:3]]==[1,1,3])
check('no snapshot means missing, not ranked zero',rows[-1]['steps'] is None and rows[-1]['rank'] is None)
check('two account leaderboards identical',board(a)==board(b))
upload(a,asrc,ap,snapshot(amember,400,revision=2))
upload(a,asrc,ap,apayload)
check('downward correction accepted and old retry ignored',next(r for r in board() if r['user_id']==aid)['steps']==400)
bad=snapshot(amember,400,revision=3); bad['interval_start']=(datetime.now(timezone.utc)-timedelta(days=1)).isoformat()
upload(a,asrc,ap,bad,expected=(400,401,403)); check('forged timezone boundary rejected')
bad=snapshot(amember,-1,revision=3)
upload(a,asrc,ap,bad,expected=(400,401,403)); check('negative steps rejected')
bad=snapshot(amember,400,revision=3); bad['day']=(datetime.now(timezone.utc)-timedelta(days=2)).date().isoformat()
upload(a,asrc,ap,bad,expected=(400,401,403)); check('pre-membership date rejected')
rpc('get_group_leaderboard',c,{'p_group_id':gid,'p_period':'today'},expected=(400,401,403)); check('unrelated leaderboard denied')
request('/rest/v1/group_daily_steps',a,expected=(401,403)); check('raw step table access denied')
rpc('remove_member',a,{'p_group_id':gid,'p_member_id':bmember})
upload(b,bsrc,bp,snapshot(bmember,999,revision=2),expected=(400,401,403)); check('removed membership rejects queued upload')
check('removal removes ranked score',all(r['user_id']!=bid for r in board()))
replacement,newproof,_=source(a,replace=True)
upload(a,asrc,ap,snapshot(amember,1000,revision=3),expected=(400,401,403)); check('revoked source rejects late retry')
upload(a,replacement,newproof,snapshot(amember,1000,revision=3),expected=(400,401,403)); check('replacement waits for next group midnight')
check('replacement preserves old score with partial coverage',next(r for r in board() if r['user_id']==aid)['steps']==400 and next(r for r in board() if r['user_id']==aid)['incomplete_days']==1)
