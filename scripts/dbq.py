"""Consulta Aurora (prod) por Data API con reintento si está en auto-pause.

Usa las credenciales AWS locales (perfil default) y lee de SSM el ARN del
cluster y del secreto: no requiere usuario/contraseña de la base.
Requiere: pip install boto3

Uso (desde la raíz del repo database):
    python scripts/dbq.py "SELECT ..."                         # imprime filas como JSON
    python scripts/dbq.py -f migrations/001_carga_documentos.sql  # ejecuta un script
        (cada sentencia debe terminar en ';' al final de línea; se ignoran
         las líneas que empiezan con '--')
"""
from __future__ import annotations

import json
import sys
import time

import boto3

REGION = "us-east-2"
BASE = "/unipaz/prod/repositorio/database"

ssm = boto3.client("ssm", region_name=REGION)
rds = boto3.client("rds-data", region_name=REGION)
ARN = ssm.get_parameter(Name=f"{BASE}/cluster-arn")["Parameter"]["Value"]
SEC = ssm.get_parameter(Name=f"{BASE}/master-secret-arn")["Parameter"]["Value"]
DB = ssm.get_parameter(Name=f"{BASE}/db-name")["Parameter"]["Value"]


def run(sql: str):
    for intento in range(8):
        try:
            r = rds.execute_statement(
                resourceArn=ARN, secretArn=SEC, database=DB, sql=sql, formatRecordsAs="JSON"
            )
            return json.loads(r.get("formattedRecords") or "[]"), r.get("numberOfRecordsUpdated")
        except rds.exceptions.DatabaseResumingException:
            print(f"Aurora reanudándose... ({intento + 1})", file=sys.stderr)
            time.sleep(15)
    raise SystemExit("Aurora no respondió")


def main() -> None:
    if sys.argv[1] == "-f":
        text = open(sys.argv[2], encoding="utf-8").read()
        # Quita comentarios de línea completa y separa por ';' al final de línea.
        lines = [l for l in text.splitlines() if not l.strip().startswith("--")]
        stmts, cur = [], []
        for l in lines:
            cur.append(l)
            if l.rstrip().endswith(";"):
                stmts.append("\n".join(cur).strip().rstrip(";"))
                cur = []
        for body in stmts:
            if not body:
                continue
            rows, upd = run(body)
            print(f"OK ({upd} filas) :: {body.splitlines()[0][:90]}")
            if rows:
                print(json.dumps(rows, ensure_ascii=False, indent=1))
    else:
        rows, _ = run(sys.argv[1])
        print(json.dumps(rows, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
