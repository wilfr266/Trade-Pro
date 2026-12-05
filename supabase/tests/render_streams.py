"""Transforme powersync/sync-streams.yaml en SQL de test (aucune dépendance).

Sortie : une table test.stream_queries(stream, query) contenant chaque requête
telle qu'elle est déployée dans PowerSync, pour que 40_powersync_streams_test.sql
l'exécute exactement. Usage : python render_streams.py <yaml> <sortie.sql>
"""
import re
import sys

source, target = sys.argv[1], sys.argv[2]
stream = None
rows = []
in_streams = False
for line in open(source, encoding='utf-8'):
    if line.startswith('streams:'):
        in_streams = True
        continue
    if not in_streams or line.lstrip().startswith('#'):
        continue
    match = re.match(r'^  (\w+):\s*$', line)
    if match:
        stream = match.group(1)
        continue
    match = re.match(r'^\s+- (SELECT .+)$', line.rstrip())
    if match and stream:
        rows.append((stream, match.group(1)))

if not rows:
    sys.exit('Aucune requête trouvée dans ' + source)
with open(target, 'w', encoding='utf-8', newline='\n') as out:
    out.write('create table test.stream_queries(stream text not null, query text not null);\n')
    out.write('grant select on test.stream_queries to authenticated, powersync_role;\n')
    for name, query in rows:
        if '$q$' in query:
            sys.exit('Requête non prise en charge par le rendu : ' + query)
        out.write(f"insert into test.stream_queries values ('{name}', $q${query}$q$);\n")
print(f'{len(rows)} requêtes rendues')
