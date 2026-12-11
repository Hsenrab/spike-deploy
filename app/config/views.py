import os

import psycopg
from azure.identity import ManagedIdentityCredential
from django.http import HttpResponse


def home(request):
    database_status = 'unavailable'
    try:
        with ManagedIdentityCredential() as credential:
            token = credential.get_token(
                'https://ossrdbms-aad.database.windows.net/.default'
            ).token
        with psycopg.connect(
            host=os.environ['DB_HOST'],
            dbname=os.environ['DB_NAME'],
            user=os.environ['DB_USER'],
            **{'password': token},
            sslmode='require',
            connect_timeout=3,
        ) as connection:
            connection.execute('SELECT 1')
        database_status = 'connected'
    except Exception:
        pass

    return HttpResponse(
        f'Hello from spike-deploy<br>Database: {database_status}',
        content_type='text/html; charset=utf-8',
    )
