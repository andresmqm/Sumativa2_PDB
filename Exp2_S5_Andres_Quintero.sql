--CASO N°1:

SHOW USER;

SET SERVEROUTPUT ON;

--VARIABLES BIND

VAR p_fecha_proceso VARCHAR2(6);
VAR p_limite NUMBER;

EXEC :p_fecha_proceso := '062021';
EXEC :p_limite := 250000;



DECLARE

--VARRAY PARA PORCENTAJES DE MOVILIZACION

TYPE t_movilizacion IS VARRAY(5) OF NUMBER;
     v_movilizacion t_movilizacion := t_movilizacion(2, 4, 5, 7, 9);

--EXCEPCION POR EL USUARIO

ex_tope_asignacion EXCEPTION;
v_codigo_error NUMBER; 

--CURSOR SIN PARÁMETROS

CURSOR c_profesional IS
    SELECT DISTINCT 
    p.numrun_prof,
    p.dvrun_prof,
    p.nombre,
    p.appaterno,
    p.apmaterno,
    p.cod_comuna,
    p.cod_profesion,
    p.cod_tpcontrato,
    p.sueldo,
    pr.nombre_profesion
    FROM profesional p
    INNER JOIN profesion pr ON (p.cod_profesion = pr.cod_profesion)
    INNER JOIN asesoria a ON (p.numrun_prof = a.numrun_prof)
    WHERE EXTRACT(MONTH FROM a.inicio_asesoria) = TO_NUMBER(SUBSTR(:p_fecha_proceso, 1, 2))
    AND EXTRACT(YEAR FROM a.inicio_asesoria) = TO_NUMBER(SUBSTR(:p_fecha_proceso, 3, 4))
    ORDER BY pr.nombre_profesion ASC, p.appaterno ASC, p.nombre ASC;


v_nro_asesorias       NUMBER;
v_total_honorarios    NUMBER;
v_pct_contrato        NUMBER;
v_pct_profesion       NUMBER;
v_asig_movil          NUMBER;
v_asig_contrato       NUMBER;
v_asig_profesion      NUMBER;
v_total_asignaciones  NUMBER;
v_mes                 NUMBER;
v_anno                NUMBER;


--REGISTRO

TYPE reg_prof IS RECORD(
numrun_prof       profesional.numrun_prof%TYPE,
dvrun_prof        profesional.dvrun_prof%TYPE,
nombre            profesional.nombre%TYPE,
appaterno         profesional.appaterno%TYPE,
apmaterno         profesional.apmaterno%TYPE,
cod_comuna        profesional.cod_comuna%TYPE,
cod_profesion     profesional.cod_profesion%TYPE,
cod_tpcontrato    profesional.cod_tpcontrato%TYPE,
sueldo            profesional.sueldo%TYPE,
nombre_profesion  profesion.nombre_profesion%TYPE

);

r_prof reg_prof;
    
BEGIN

--TRUNCAR TABLAS

EXECUTE IMMEDIATE 'TRUNCATE TABLE detalle_asignacion_mes';
EXECUTE IMMEDIATE 'TRUNCATE TABLE resumen_mes_profesion';
EXECUTE IMMEDIATE 'TRUNCATE TABLE errores_proceso';
    
BEGIN

--DROP DE SECUENCIAS

EXECUTE IMMEDIATE 'DROP SEQUENCE SQ_ERRORES';
EXCEPTION WHEN OTHERS THEN NULL;

END;

EXECUTE IMMEDIATE 'CREATE SEQUENCE SQ_ERRORES START WITH 1 INCREMENT BY 1';


-- VARIABLES BIND DEL AÑO Y MES

v_mes  := TO_NUMBER(SUBSTR(:p_fecha_proceso, 1, 2));
v_anno := TO_NUMBER(SUBSTR(:p_fecha_proceso, 3, 4));

OPEN c_profesional; 

LOOP

FETCH c_profesional INTO r_prof;
EXIT WHEN c_profesional%NOTFOUND;


-- SELECT PARA CONTAR Y SUMAR

SELECT COUNT(*),
NVL(SUM(honorario), 0)
INTO v_nro_asesorias, v_total_honorarios
FROM asesoria
WHERE numrun_prof = r_prof.numrun_prof
AND EXTRACT(MONTH FROM inicio_asesoria) = v_mes
AND EXTRACT(YEAR FROM inicio_asesoria) = v_anno;


--ASIGNACIÓN DE MOVILIZACIÓN EXTRA

v_asig_movil := 0;

IF r_prof.cod_comuna = 82 AND v_total_honorarios < 350000 THEN
   v_asig_movil := ROUND(v_total_honorarios * (v_movilizacion(1)/100));
   
ELSIF r_prof.cod_comuna = 83 THEN
    v_asig_movil := ROUND(v_total_honorarios * (v_movilizacion(2)/100));
    
ELSIF r_prof.cod_comuna = 85 AND v_total_honorarios < 400000 THEN
    v_asig_movil := ROUND(v_total_honorarios * (v_movilizacion(3)/100));
    
ELSIF r_prof.cod_comuna = 86 AND v_total_honorarios < 800000 THEN
    v_asig_movil := ROUND(v_total_honorarios * (v_movilizacion(4)/100));
    
ELSIF r_prof.cod_comuna = 89 AND v_total_honorarios < 680000 THEN
    v_asig_movil := ROUND(v_total_honorarios * (v_movilizacion(5)/100));
    
END IF;

--INCENTIVO POR TIPO CONTRATO

SELECT incentivo
INTO v_pct_contrato
FROM tipo_contrato
WHERE cod_tpcontrato = r_prof.cod_tpcontrato;
        
v_asig_contrato := ROUND(v_total_honorarios * (v_pct_contrato/100));


--ASIGNACIÓN POR PROFESIÓN

BEGIN

SELECT asignacion
INTO v_pct_profesion
FROM porcentaje_profesion
WHERE cod_profesion = r_prof.cod_profesion;

v_asig_profesion := ROUND(r_prof.sueldo * (v_pct_profesion/100));
        
EXCEPTION WHEN NO_DATA_FOUND THEN

INSERT INTO errores_proceso 
 VALUES ( SQ_ERROR.NEXTVAL, 'ORA-01403: No se ha encontrado ningún dato', 
        'Error al obtener porcentaje de asignación para el run Nro. ' || r_prof.numrun_prof);

v_asig_profesion := 0;

END;

--TOTAL ASIGNACIONES Y TOPE EXCEPCIÓN

v_total_asignaciones := v_asig_movil + v_asig_contrato + v_asig_profesion;

BEGIN

IF v_total_asignaciones > :p_limite THEN
    RAISE ex_tope_asignacion;

END IF;
       
EXCEPTION WHEN ex_tope_asignacion THEN

INSERT INTO errores_proceso
VALUES (SQ_ERROR.NEXTVAL, 'TOPE_SUPERADO', 'Se reemplazó el monto total de las asignaciones calculadas de '
         || v_total_asignaciones || ' por el monto límite de ' || :p_limite || ' para el run Nro. ' || r_prof.numrun_prof);

v_total_asignaciones := :p_limite;

END;

--INSERCIÓN DETALLE MENSUAL

INSERT INTO detalle_asignacion_mes
VALUES ( v_mes, v_anno, r_prof.numrun_prof || '-' || r_prof.dvrun_prof,
         r_prof.appaterno || ' ' || r_prof.nombre,
         r_prof.nombre_profesion,
         v_nro_asesorias,
         v_total_honorarios,
         v_asig_movil,
         v_asig_contrato,
         v_asig_profesion,
         v_total_asignaciones
);

END LOOP;

CLOSE c_profesional;


COMMIT;

INSERT INTO resumen_mes_profesion
SELECT
TO_NUMBER(:p_fecha_proceso),
d.profesion,
SUM(d.nro_asesorias),
SUM(d.monto_honorarios),
SUM(d.monto_movil_extra),
SUM(d.monto_asig_tipocont),
SUM(d.monto_asig_profesion),
SUM(d.monto_total_asignaciones)
FROM detalle_asignacion_mes d
GROUP BY d.profesion
ORDER BY d.profesion ASC;

COMMIT; 

DBMS_OUTPUT.PUT_LINE('PROCESO EJECUTADO CORRECTAMENTE');

END;
/


SELECT * FROM detalle_asignacion_mes;     
SELECT * FROM resumen_mes_profesion;   
SELECT * FROM errores_proceso;   


