# Additional local-only transactional capacity, coverage and Edge authorization checks.
from concurrent.futures import ThreadPoolExecutor

def sql(command):
    return subprocess.check_output(['docker','exec','-i','supabase_db_pedometer','psql','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-Atc',command],text=True).strip()
fid,f=account('CapacityOwner'); hid,h=account('CapacityA'); iid,i=account('CapacityB')
fg=rpc('create_group',f,{'p_name':'TEST capacity','p_consent':'2026-09-24'})
fc=rpc('create_or_rotate_invite',f,{'p_group_id':fg})
try:
    sql('update private.limits set members_per_group=2')
    with ThreadPoolExecutor(max_workers=2) as pool:
        results=list(pool.map(lambda token:rpc('join_group',token,{'p_code':fc,'p_consent':'2026-09-24'}),[h,i]))
    check('concurrent joins cannot exceed member limit',sum('error' not in r for r in results)==1 and len(rpc('get_group_members',f,{'p_group_id':fg}))==2)
finally:
    sql('update private.limits set members_per_group=50')

# Calendar calculations checked inside actual Postgres (not just Swift mirrors).
check('server spring DST is 23 hours',sql("select extract(epoch from (('2026-03-09'::timestamp at time zone 'America/New_York')-('2026-03-08'::timestamp at time zone 'America/New_York')))::int")=='82800')
check('server autumn DST is 25 hours',sql("select extract(epoch from (('2026-11-02'::timestamp at time zone 'America/New_York')-('2026-11-01'::timestamp at time zone 'America/New_York')))::int")=='90000')
# Make only synthetic local fixtures eligible since Monday; known days must not imply complete coverage.
sql(f"update public.groups set created_at=date_trunc('week', now() at time zone timezone) at time zone timezone where id='{gid}'; update public.group_memberships set eligible_from=(date_trunc('week',now() at time zone 'America/New_York'))::date where group_id='{gid}'")
week=board(period='week')
check('weekly coverage reports eligible missing days',all(r['days_received'] < r['days_expected'] for r in week) if datetime.now(ZoneInfo('America/New_York')).weekday()>0 else all(r['days_expected']==1 for r in week))
check('weekly total uses latest daily snapshot once',next(r for r in week if r['user_id']==aid)['steps']==400)
series=rpc('get_group_week_days',a,{'p_group_id':gid})
check('member chart totals match weekly leaderboard',all(sum(x['steps'] or 0 for x in series if x['membership_id']==r['membership_id'])==(r['steps'] or 0) for r in week))
sql(f"update storage.objects set created_at=now()-interval '2 days' where bucket_id='avatars' and name='{group_photo}'")
check('referenced group photo excluded from cleanup',group_photo not in [x['name'] for x in rpc('avatar_cleanup_candidates',service)])
rpc('set_group_photo',a,{'p_group_id':gid})
check('removed group photo becomes cleanup candidate',group_photo in [x['name'] for x in rpc('avatar_cleanup_candidates',service)])
rpc('set_group_photo',a,{'p_group_id':gid,'p_path':group_photo},expected=(400,401,403))
check('cleanup marker prevents photo resurrection')
request('/rest/v1/account_deletion_jobs',a,expected=(401,403))
check('deletion jobs inaccessible to ordinary accounts')
request('/functions/v1/delete-account',body={'confirm':'DELETE'},expected=(401,))
check('deletion Edge rejects anonymous requests')
request('/functions/v1/delete-account',f,{'confirm':'NO'},expected=(400,))
check('deletion Edge requires explicit confirmation')
request('/functions/v1/delete-account',f,{'confirm':'DELETE','authorization_code':'fixture'},expected=(400,))
check('deletion Edge requires matching Apple identity')
request('/functions/v1/maintenance',f,{},expected=(401,))
check('maintenance Edge rejects user tokens')
# Exercise actual retryable Auth/Storage cleanup with a synthetic pre-revoked job.
# This deliberately does not claim to test Apple's external revocation service.
envfile=os.environ.get('PEDOMETER_TEST_ENV','/tmp/pedometer-functions.env')
if os.path.exists(envfile):
    secret=dict(line.rstrip('\n').split('=',1) for line in open(envfile) if '=' in line)['MAINTENANCE_SECRET']
    jid,j=account('DeletionCleanup')
    path=f'{jid}/{uuid.uuid4()}.jpg'
    request('/storage/v1/object/avatars/'+path,j,b'SYNTHETIC DELETION FIXTURE',content_type='image/jpeg')
    rpc('set_avatar',j,{'p_path':path})
    owned=rpc('create_group',j,{'p_name':'TEST deleted with owner','p_consent':'2026-09-24'})
    request('/rest/v1/account_deletion_jobs',service,{'user_id':jid,'apple_revoked':True},key=service)
    request('/functions/v1/maintenance',secret,{})
    request('/auth/v1/admin/users/'+jid,service,key=service,expected=(404,))
    users.remove(jid)
    check('durable cleanup removes synthetic Auth account')
    check('owner deletion cascades owned groups',sql(f"select count(*) from public.groups where id='{owned}'")=='0')
    request('/storage/v1/object/authenticated/avatars/'+path,service,key=service,expected=(400,404))
    check('durable cleanup removes avatar bytes')
    request('/functions/v1/maintenance',secret,{})
    check('maintenance is safely repeatable')
