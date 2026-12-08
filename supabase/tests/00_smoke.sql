begin;
create extension if not exists pgtap;
select plan(2);
select ok(true, 'il harness esegue pgTAP');
select has_schema('auth', 'bootstrap: schema auth presente');
select * from finish();
rollback;
