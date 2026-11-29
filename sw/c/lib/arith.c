/* aritmetica.c - Rutinas de aritmética que GCC llama y la libgcc del PDP-11 no trae
 *
 * Sin EIS (-m10, el juego de la 11/10), GCC llama a rutinas para multiplicar,
 * dividir con signo en 16 bits y hacer XOR que la libgcc del destino
 * pdp11-aout no incluye. Aquí, la división con signo, apoyada en la sin signo
 * de libgcc (__udivhi3, __umodhi3). La multiplicación y el XOR están en mul.s y
 * xor.s: en C, GCC reconoce el bucle o la expresión y vuelve a llamar a la
 * misma rutina. Con EIS no se usan.
 */

/* División y resto de 16 bits con signo, truncando hacia cero (como C) */
int __divhi3(int a, int b)
{
    int neg = (a < 0) != (b < 0);
    unsigned q = (unsigned)(a < 0 ? -a : a) / (unsigned)(b < 0 ? -b : b);
    return neg ? -(int)q : (int)q;
}

int __modhi3(int a, int b)
{
    unsigned r = (unsigned)(a < 0 ? -a : a) % (unsigned)(b < 0 ? -b : b);
    return a < 0 ? -(int)r : (int)r;
}

