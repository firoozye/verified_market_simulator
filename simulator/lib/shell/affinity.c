#define _GNU_SOURCE
#include <sched.h>
#include <pthread.h>
#include <caml/mlvalues.h>
#include <caml/memory.h>

CAMLprim value caml_pin_thread(value v_core_id) {
    CAMLparam1(v_core_id);
    int core_id = Int_val(v_core_id);
    
    cpu_set_t cpuset;
    CPU_ZERO(&cpuset);
    CPU_SET(core_id, &cpuset);
    
    pthread_t current_thread = pthread_self();
    pthread_setaffinity_np(current_thread, sizeof(cpu_set_t), &cpuset);
    
    CAMLreturn(Val_unit);
}
