import sqlite3

conn = sqlite3.connect(r'D:\deepcloud\backend\engine-service\hikerV8.66(1)\hiker_54.db')
cursor = conn.cursor()
cursor.execute("SELECT id, title, author, version, url FROM articlelistrule WHERE title LIKE '%聚阅%' OR title LIKE '%云盘君%' OR title LIKE '%简%' ORDER BY id")
rows = cursor.fetchall()
print(f'Found {len(rows)} rules:')
for r in rows:
    print(r)
