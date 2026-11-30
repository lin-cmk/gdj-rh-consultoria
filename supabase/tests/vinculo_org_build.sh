set -e
M=$(cd "$(dirname "$0")/../migrations" && pwd)
P="psql -v ON_ERROR_STOP=1 -q -d gdjr3"
su postgres -c "dropdb --if-exists gdjr3; createdb gdjr3"
run(){ su postgres -c "$P -f $1" ; }
su postgres -c "$P" < "$(dirname "$0")/vinculo_org_stub.sql"
for f in 20261126162000_fichas_parceria.sql 20261128124951_portal_partner_access_hml.sql 20261128200914_gdj_portal_crm_vagas.sql 20261128210253_gdj_portal_staff_ficha_submission.sql 20261128231002_gdj_portal_sync_crm_vagas.sql 20261130200000_gdj_portal_perfil_vaga.sql; do echo "== $f"; run $M/$f; done
