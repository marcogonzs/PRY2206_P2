SHOW USER;

DESC CLIENTE;
DESC TARJETA_CLIENTE;
DESC TRANSACCION_TARJETA_CLIENTE;
DESC TIPO_TRANSACCION_TARJETA;

VARIABLE v_periodo NUMBER;
EXEC :v_periodo := EXTRACT(YEAR FROM SYSDATE);

DECLARE

    TYPE t_tipos IS VARRAY(2) OF NUMBER;
    v_tipos t_tipos := t_tipos(2,3);

    TYPE r_det IS RECORD(
        numrun            CLIENTE.numrun%TYPE,
        dvrun             CLIENTE.dvrun%TYPE,
        nro_tarjeta       TARJETA_CLIENTE.nro_tarjeta%TYPE,
        nro_transaccion   TRANSACCION_TARJETA_CLIENTE.nro_transaccion%TYPE,
        fecha_transaccion TRANSACCION_TARJETA_CLIENTE.fecha_transaccion%TYPE,
        monto_transaccion TRANSACCION_TARJETA_CLIENTE.monto_total_transaccion%TYPE,
        cod_tptran        TRANSACCION_TARJETA_CLIENTE.cod_tptran_tarjeta%TYPE,
        nombre_tptran     TIPO_TRANSACCION_TARJETA.nombre_tptran_tarjeta%TYPE
    );

    v_reg r_det;

    CURSOR c_detalle IS
        SELECT  c.numrun,
                c.dvrun,
                t.nro_tarjeta,
                t.nro_transaccion,
                t.fecha_transaccion,
                t.monto_total_transaccion,
                t.cod_tptran_tarjeta,
                tp.nombre_tptran_tarjeta
        FROM    transaccion_tarjeta_cliente t
                JOIN tarjeta_cliente tc
                  ON tc.nro_tarjeta = t.nro_tarjeta
                JOIN cliente c
                  ON c.numrun = tc.numrun
                JOIN tipo_transaccion_tarjeta tp
                  ON tp.cod_tptran_tarjeta = t.cod_tptran_tarjeta
        WHERE   t.cod_tptran_tarjeta IN (v_tipos(1), v_tipos(2))
        AND     EXTRACT(YEAR FROM t.fecha_transaccion) = :v_periodo - 1
        ORDER BY t.fecha_transaccion, c.numrun;

    CURSOR c_resumen(p_cod_tipo NUMBER) IS
        SELECT  TO_CHAR(t.fecha_transaccion,'MMYYYY') mes_anno,
                SUM(t.monto_total_transaccion) total_monto,
                MAX(tp.nombre_tptran_tarjeta) nombre_tipo
        FROM    transaccion_tarjeta_cliente t
                JOIN tipo_transaccion_tarjeta tp
                  ON tp.cod_tptran_tarjeta = t.cod_tptran_tarjeta
        WHERE   t.cod_tptran_tarjeta = p_cod_tipo
        AND     EXTRACT(YEAR FROM t.fecha_transaccion) = :v_periodo - 1
        GROUP BY TO_CHAR(t.fecha_transaccion,'MMYYYY')
        ORDER BY TO_CHAR(t.fecha_transaccion,'MMYYYY');

    v_aporte    NUMBER;
    v_total_reg NUMBER;
    v_contador  NUMBER := 0;

    e_tramo_inexistente EXCEPTION;

BEGIN

    /* Truncado de tablas de salida */
    EXECUTE IMMEDIATE 'TRUNCATE TABLE detalle_aporte_sbif';
    EXECUTE IMMEDIATE 'TRUNCATE TABLE resumen_aporte_sbif';

    /* Total de registros a procesar */
    SELECT COUNT(*)
    INTO   v_total_reg
    FROM   transaccion_tarjeta_cliente
    WHERE  cod_tptran_tarjeta IN (v_tipos(1), v_tipos(2))
    AND    EXTRACT(YEAR FROM fecha_transaccion) = :v_periodo - 1;

    /* Procesamiento de detalle */
    OPEN c_detalle;

    LOOP
        FETCH c_detalle INTO v_reg;
        EXIT WHEN c_detalle%NOTFOUND;

        BEGIN
            SELECT ROUND(v_reg.monto_transaccion * porc_aporte_sbif / 100)
            INTO   v_aporte
            FROM   tramo_aporte_sbif
            WHERE  v_reg.monto_transaccion
                   BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;

        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE e_tramo_inexistente;
        END;

        INSERT INTO detalle_aporte_sbif
        (
            numrun,
            dvrun,
            nro_tarjeta,
            nro_transaccion,
            fecha_transaccion,
            tipo_transaccion,
            monto_transaccion,
            aporte_sbif
        )
        VALUES
        (
            v_reg.numrun,
            v_reg.dvrun,
            v_reg.nro_tarjeta,
            v_reg.nro_transaccion,
            v_reg.fecha_transaccion,
            v_reg.nombre_tptran,
            v_reg.monto_transaccion,
            v_aporte
        );

        v_contador := v_contador + 1;

    END LOOP;

    CLOSE c_detalle;

    /* Procesamiento de resumen */
    FOR i IN 1 .. v_tipos.COUNT LOOP

        FOR r IN c_resumen(v_tipos(i)) LOOP

            BEGIN
                SELECT ROUND(r.total_monto * porc_aporte_sbif / 100)
                INTO   v_aporte
                FROM   tramo_aporte_sbif
                WHERE  r.total_monto
                       BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;

            EXCEPTION
                WHEN NO_DATA_FOUND THEN
                    RAISE e_tramo_inexistente;
            END;

            INSERT INTO resumen_aporte_sbif
            (
                mes_anno,
                tipo_transaccion,
                monto_total_transacciones,
                aporte_total_abif
            )
            VALUES
            (
                r.mes_anno,
                r.nombre_tipo,
                r.total_monto,
                v_aporte
            );

        END LOOP;

    END LOOP;

    /* Confirmacion controlada */
    IF v_contador = v_total_reg THEN
        COMMIT;
    ELSE
        ROLLBACK;
        RAISE_APPLICATION_ERROR(-20010,'No se procesaron todos los registros');
    END IF;

EXCEPTION

    /* Excepción predefinida */
    WHEN ZERO_DIVIDE THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('Error: división por cero');

    /* Excepción no predefinida */
    WHEN VALUE_ERROR THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('Error: error de conversion de datos');

    /* Excepción definida por el usuario */
    WHEN e_tramo_inexistente THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('No existe tramo valido en TRAMO_APORTE_SBIF');

END;
/
