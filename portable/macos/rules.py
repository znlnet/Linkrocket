"""Build offline Xray routing data. Inputs are pinned, never run as code."""
import collections, hashlib, ipaddress, json, re, shutil, subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.parse import quote

HERE = Path(__file__).resolve().parent
SOURCE = {
    'rules': 'Johnshall/Shadowrocket-ADBlock-Rules-Forever/216e663f478537c6598a9c232594998089c120f5',
    'syn': 'SynlenceLab/SynlenceRule/0061b1f60ce439c005abdbe3e01c4d5ae618c42b',
    'loyal': 'Loyalsoldier/v2ray-rules-dat/fd12d895947a03aabf20211a8f76f2e4cf5b903f',
    'apple': 'blackmatrix7/ios_rule_script/master',
}
# Generated data is on the release branch. Its license is on master.
LOYAL_LICENSE = 'b50a6a4e51d2b65e3630bed7b3d8b91427447180'
NAMES = {
 'sr_cnip_ad':'国内外划分 + 去广告', 'sr_cnip':'国内外划分',
 'sr_top500_banlist_ad':'黑名单 + 去广告','sr_top500_banlist':'黑名单',
 'sr_top500_whitelist_ad':'白名单 + 去广告','sr_top500_whitelist':'白名单',
 'sr_direct_banad':'全局直连 + 去广告','sr_proxy_banad':'全局代理 + 去广告',
 'sr_backcn_ad':'回国 + 去广告','sr_backcn':'回国',
 'sr_ad_only':'仅去广告（叠加国内外划分）', 'lazy':'懒人配置','lazy_group':'懒人配置 · 策略组',
 'sr_adb':'旧版黑名单 + 去广告',
}

def fetch(cache, name, digest):
    path = cache/name
    if path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == digest:
        return
    folder, rel = name.split('/', 1)
    repo, rev = SOURCE[folder].rsplit('/', 1)
    if name == 'loyal/LICENSE':
        rev = LOYAL_LICENSE
    path.parent.mkdir(parents=True, exist_ok=True)
    for url in (f'https://cdn.jsdelivr.net/gh/{repo}@{rev}/{quote(rel)}',
                f'https://raw.githubusercontent.com/{repo}/{rev}/{quote(rel)}'):
        tmp = path.with_name(path.name + '.part')
        try:
            result = subprocess.run(['curl', '-fsSL', '--proto', '=https', '--proto-redir', '=https',
                                     '--connect-timeout', '8', '--max-time', '45', '--retry', '1', '-o', tmp, url])
            if result.returncode == 0 and hashlib.sha256(tmp.read_bytes()).hexdigest() == digest:
                tmp.replace(path)
                return
        finally:
            tmp.unlink(missing_ok=True)
    raise ValueError('Could not fetch verified rule: ' + name)


def enhanced_rules(folder):
    blocks = []
    for file, dest in [('direct-list.txt', 'direct'), ('gfw.txt', 'proxy')]:
        values = []
        for line in (folder/file).read_text(encoding='utf-8').splitlines():
            if line.startswith(('full:', 'regexp:')):
                values.append(line)
            elif re.fullmatch(r'[a-zA-Z0-9.-]+', line):
                values.append('domain:' + line)
            else:
                raise ValueError('Unexpected domain syntax in ' + file)
        if not values:
            raise ValueError('Empty list: ' + file)
        blocks.append({'kind': 'domain', 'dest': dest, 'values': values})
    return blocks


def compile_rules(cache, res):
    manifest=json.loads((HERE/'rules.lock.json').read_text(encoding='utf-8'))
    with ThreadPoolExecutor(max_workers=5) as pool:
        list(pool.map(lambda name: fetch(cache, name, manifest[name]), manifest))
    data={'profiles':{},'sets':{},'groups':{}}
    def rows(name,section=None):
        if name not in manifest:raise ValueError(name)
        active=section is None
        for line in (cache/name).read_text(encoding='utf-8').splitlines():
            line=line.partition('#')[0].strip()
            if not line:continue
            if line.startswith('['):active=line==section
            elif active:yield line
    for line in rows('rules/lazy_group.conf','[Proxy Group]'):
        key,_,opts=line.partition('=')
        if opts.strip().startswith('select,'):
            data['groups'][key.strip().upper()]=opts.split('policy-select-name=')[1].lower()
    def expand(name):
        for line in rows('rules/'+name+'.conf','[Rule]'):
            r=line.split(',')
            if r[0]=='FINAL':
                yield 'FINAL','',r[1].lower()
            elif r[0]=='RULE-SET':
                key=None
                for prefix,folder in [('https://raw.githubusercontent.com/SynlenceLab/SynlenceRule/main/','syn/'),
                                      ('https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/','apple/')]:
                    if r[1].startswith(prefix):key=folder+r[1][len(prefix):]
                for item in rows(key):
                    kind,value,*rest=item.split(',')
                    if kind!='URL-REGEX' and rest and rest!=['no-resolve']:raise ValueError(item)
                    yield kind,value,r[2].lower()
            else:yield r[0],r[1],r[2].lower()
    for name,title in NAMES.items():
        result={'title':title,'rules':[],'count':0,'skipped':collections.Counter()}
        last=None
        buckets={}
        def flush():
            for kind,values in buckets.items():
                if not values:continue
                key=hashlib.sha256(json.dumps(values).encode()).hexdigest()
                data['sets'][key]=values
                result['rules'].append({'kind':kind,'key':key,'dest':last})
            buckets.clear()
        source=expand(name)
        if name=='sr_ad_only':
            import itertools
            source=itertools.chain(source,expand('sr_cnip'))
        for kind,val,dest in source:
            if dest not in ('proxy','direct','reject'):
                dest=dest.upper()
                if dest not in data['groups']:raise ValueError(dest)
            if kind=='FINAL':
                if dest not in ('direct','proxy'):raise ValueError(dest)
                result['final']=dest
                continue
            if kind in ('URL-REGEX','USER-AGENT','IP-ASN'):
                result['skipped'][kind]+=1
                continue
            if dest!=last:flush();last=dest
            mode='domain'
            val=val.lower()
            if kind=='IP-CIDR':mode='ip';val=str(ipaddress.ip_network(val,strict=False))
            elif kind=='GEOIP' and val=='cn':mode='ip';val='geoip:cn'
            elif kind=='DOMAIN':val='full:'+val
            elif kind=='DOMAIN-SUFFIX':val='domain:'+val
            elif kind=='DOMAIN-KEYWORD':val='keyword:'+val
            elif kind=='DOMAIN-WILDCARD':
                val='regexp:^'+re.escape(val).replace(r'\*','.*').replace(r'\?','.')+'$'
            else:raise ValueError(kind)
            buckets.setdefault(mode,[]).append(val)
            result['count']+=1
        flush()
        if not result.get('final') or not result['count']:raise ValueError(name)
        data['profiles'][name]=result
        print(name,result['count'],dict(result['skipped']),result['final'],flush=True)
    data['enhanced']=enhanced_rules(cache/'loyal')
    (res/'routing.json').write_text(json.dumps(data,ensure_ascii=False,separators=(',',':')),encoding='utf-8')
    licenses=res/'licenses'
    licenses.mkdir(exist_ok=True)
    for src in SOURCE:
        shutil.copyfile(cache/src/'LICENSE',licenses/('Routing-'+src+'.txt'))
    shutil.copyfile(HERE/'rules.lock.json',licenses/'Routing-hashes.json')
    (licenses/'Routing.txt').write_text("""Routing data · Offline adaptation, 2026-12-28
Johnshall & Moshel · Shadowrocket-ADBlock-Rules-Forever · CC BY-SA 4.0
https://creativecommons.org/licenses/by-sa/4.0/
The Johnshall rule adaptation remains under CC BY-SA 4.0.
SynlenceLab · SynlenceRule · GPLv3, separate external lists.
blackmatrix7 · ios_rule_script · GPLv2, separate AppleNews list.
Loyalsoldier · v2ray-rules-dat · GPLv3, separate optional direct-list.txt and
gfw.txt lists. Bare domains use suffix matching. Exact and regex entries are preserved.
https://github.com/Loyalsoldier/v2ray-rules-dat/blob/"""+LOYAL_LICENSE+"""/LICENSE
We extracted routing fields, translated wildcard matches and combined adjacent
entries by destination. URL inspection, user-agent and ASN matches are omitted.
Only ads uses sr_cnip for remaining requests. No DNS overrides or TLS interception.
Original sources and corresponding text licenses are identified here and in
Routing-hashes.json. Rebuild with portable/macos/rules.py.
"""+''.join('https://github.com/'+s.rsplit('/',1)[0]+'/tree/'+s.rsplit('/',1)[1]+'\n' for s in SOURCE.values()),encoding='utf-8')
