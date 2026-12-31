/* Independent trusted-native OSDI 0.4 point observer. No COSDI/runtime linkage. */
#include "osdi_0_4.h"
#include <dlfcn.h>
#include <errno.h>
#include <limits.h>
#include <math.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

static void fail(const char *message) { fprintf(stderr, "%s\n", message); exit(2); }
static void *allocate(size_t count, size_t size) {
    if (size && count > SIZE_MAX / size) fail("allocation overflow");
    void *value = calloc(count ? count : 1, size);
    if (!value) fail("allocation failed");
    return value;
}
static void *checked(void *base, size_t size, uint32_t offset, size_t length) {
    if (offset > size || length > size-offset) fail("instance span out of bounds");
    return (char *)base+offset;
}
static double number(const char *text) {
    char *end; errno=0; double value=strtod(text,&end);
    if (errno || end==text || *end || !isfinite(value)) fail("invalid finite number");
    return value;
}
static void real(double value) {
    if (!isfinite(value)) fail("nonfinite observation");
    if (value==0 && signbit(value)) { fputs("-0.0",stdout); return; }
    printf("%.17g",value);
}
static void string(const char *text) {
    if (!text) fail("null observed string");
    putchar('"');
    for (;*text;++text) {
        unsigned char value=(unsigned char)*text;
        if (value=='"' || value=='\\') { putchar('\\'); putchar(value); }
        else if (value<32) printf("\\u%04x",value);
        else putchar(value);
    }
    putchar('"');
}
static void vector(const double *values,uint32_t count) {
    putchar('[');
    for(uint32_t index=0;index<count;++index) { if(index)putchar(','); real(values[index]); }
    putchar(']');
}
/* Preserve invalid PSD as observed evidence so consumers can prove typed rejection. */
static void noise_vector(const double *values,uint32_t count) {
    putchar('[');
    for(uint32_t index=0;index<count;++index) {
        if(index)putchar(',');
        if(isnan(values[index]))string("NaN");
        else if(isinf(values[index]))string(signbit(values[index])?"-Infinity":"Infinity");
        else real(values[index]);
    }
    putchar(']');
}
static uint32_t representative(uint32_t *parents,uint32_t index) {
    while(parents[index]!=index) index=parents[index];
    return index;
}
static uint32_t parameter(OsdiDescriptor *descriptor,const char *name) {
    uint32_t found=UINT32_MAX;
    for(uint32_t index=0;index<descriptor->num_params;++index) {
        OsdiParamOpvar *entry=&descriptor->param_opvar[index];
        for(uint32_t alias=0;alias<=entry->num_alias;++alias) {
            if(!strcmp(entry->name[alias],name)) {
                if(found!=UINT32_MAX && found!=index) fail("ambiguous parameter");
                found=index;
            }
        }
    }
    if(found==UINT32_MAX) fail("unknown parameter");
    return found;
}
/* The calling setup phase owns one bounded, ordered log. */
typedef struct {
    size_t count,used;
    struct { uint32_t level; size_t offset; } entries[128];
    char bytes[65536];
} SetupLog;

static void log_message(void *handle,const char *message,uint32_t level) {
    if(!message)fail("missing log message");
    SetupLog *log=handle;
    if(log) {
        size_t capacity=sizeof(log->bytes)-log->used;
        size_t length=strnlen(message,capacity);
        if(length==capacity || log->count==128)fail("diagnostic budget exceeded");
        log->entries[log->count].level=level;
        log->entries[log->count++].offset=log->used;
        memcpy(log->bytes+log->used,message,length+1);
        log->used+=length+1;
    }
    fprintf(stderr,"model[%u] %s\n",level,message);
    if(!(level&LOG_FMT_ERR))free((void *)message);
}

static void setup_observations(const SetupLog *log,uint32_t flags) {
    printf(",\"setupFlags\":%u,\"setupDiagnostics\":[",flags);
    for(size_t i=0;i<log->count;++i) {
        if(i)putchar(',');
        printf("{\"level\":%u,\"message\":",log->entries[i].level);
        string(log->bytes+log->entries[i].offset);
        putchar('}');
    }
    putchar(']');
}
static void initialized(OsdiInitInfo *info,const char *stage,bool records_outcomes) {
    uint32_t allowed=records_outcomes?(EVAL_RET_FLAG_FINISH|EVAL_RET_FLAG_STOP):0;
    if((info->flags&~allowed) || info->num_errors) {
        printf("{\"failure\":{\"stage\":");string(stage);
        printf(",\"flags\":%u,\"count\":%u,\"errors\":[",info->flags,info->num_errors);
        for(uint32_t index=0;index<info->num_errors;++index) {
            if(index)putchar(',');
            printf("{\"code\":%u,\"parameterID\":%u}",info->errors[index].code,info->errors[index].payload.parameter_id);
        }
        puts("]}}");exit(2);
    }
}
static void value(void *pointer,uint32_t type) {
    if(!pointer)fail("parameter read rejected");
    if(type==PARA_TY_REAL) { printf("{\"kind\":\"real\",\"real\":");real(*(double *)pointer);putchar('}'); }
    else if(type==PARA_TY_INT)printf("{\"kind\":\"integer\",\"integer\":%d}",*(int32_t *)pointer);
    else if(type==PARA_TY_STR) { printf("{\"kind\":\"string\",\"string\":");string(*(char **)pointer);putchar('}'); }
    else fail("unsupported parameter scalar type");
}
/* Operating-point values can be nonfinite, because no circuit equation uses them. */
static void observation(void *pointer,uint32_t type) {
    if(pointer && type==PARA_TY_REAL && !isfinite(*(double *)pointer)) {
        double observed=*(double *)pointer;
        printf("{\"kind\":\"real\",\"nonfinite\":");
        string(isnan(observed)?"nan":(observed>0?"infinity":"-infinity"));putchar('}');
    } else value(pointer,type);
}
/* SPICE3F5 DEVpnjlim, written apart from the SDK so that the comparison is independent. */
static double limit_junction(bool initialize,bool *changed,double vnew,double vold,double vt,double vcrit) {
    *changed=true;
    if(initialize)return vcrit;
    if(vnew<=vcrit||fabs(vnew-vold)<=vt+vt) { *changed=false;return vnew; }
    if(vold<=0)return vt*log(vnew/vt);
    double arg=1+(vnew-vold)/vt;
    return arg>0?vold+vt*log(arg):vcrit;
}
static void attributes(OsdiAttribute *table,uint32_t start,uint32_t count) {
    putchar('[');
    for(uint32_t index=start;index<start+count;++index) {
        if(index!=start)putchar(',');
        printf("{\"name\":");string(table[index].name);printf(",\"value\":");
        uint32_t type=table[index].value_type;
        value(&table[index].value,type==ATTR_TYPE_STR?PARA_TY_STR:(type==ATTR_TYPE_INT?PARA_TY_INT:PARA_TY_REAL));putchar('}');
    }
    putchar(']');
}
static void optional_index(const char *name,uint32_t index) { if(index!=UINT32_MAX)printf(",\"%s\":%u",name,index); }
static void descriptions(void *library) {
    uint32_t *nature_count=dlsym(library,"OSDI_NATURES_LEN"),*discipline_count=dlsym(library,"OSDI_DISCIPLINES_LEN");
    OsdiNature *natures=dlsym(library,"OSDI_NATURES");OsdiDiscipline *disciplines=dlsym(library,"OSDI_DISCIPLINES");
    OsdiAttribute *table=dlsym(library,"OSDI_ATTRIBUTES");
    printf(",\"natures\":[");
    for(uint32_t index=0;natures&&index<*nature_count;++index) {
        OsdiNature *item=natures+index;if(index)putchar(',');
        printf("{\"name\":");string(item->name);printf(",\"parentKind\":%u,\"parentIndex\":%u",item->parent_type,item->parent);
        optional_index("derivativeNatureIndex",item->ddt);optional_index("integralNatureIndex",item->idt);
        printf(",\"attributes\":");attributes(table,item->attr_start,item->num_attr);putchar('}');
    }
    printf("],\"disciplines\":[");
    for(uint32_t index=0;disciplines&&index<*discipline_count;++index) {
        OsdiDiscipline *item=disciplines+index;uint32_t start=item->attr_start;if(index)putchar(',');
        printf("{\"name\":");string(item->name);
        optional_index("flowNatureIndex",item->flow);optional_index("potentialNatureIndex",item->potential);
        printf(",\"domain\":%u,\"flowAttributes\":",item->domain);attributes(table,start,item->num_flow_attr);start+=item->num_flow_attr;
        printf(",\"potentialAttributes\":");attributes(table,start,item->num_potential_attr);start+=item->num_potential_attr;
        printf(",\"userAttributes\":");attributes(table,start,item->num_user_attr);putchar('}');
    }
    putchar(']');
}
static void corrections(const char *name,OsdiDescriptor *d,void *instance,bool resistive) {
    printf(",\"%s\":[",name);
    for(uint32_t index=0;index<d->num_nodes;++index) {
        uint32_t offset=resistive?d->nodes[index].resist_limit_rhs_off:d->nodes[index].react_limit_rhs_off;
        if(index)putchar(',');
        real(offset==UINT32_MAX?0:*(double *)checked(instance,d->instance_size,offset,sizeof(double)));
    }
    putchar(']');
}
/* The observer owns all data until serialization. A later model access may
 * invalidate a returned address, so copy each value before the next access. */
typedef struct {
    void *data;
    bool given;
} Observation;

static Observation *observe_parameters(OsdiDescriptor *d,void *instance,void *model) {
    Observation *rows=allocate((size_t)d->num_params*2,sizeof(Observation));
    size_t remaining=16777216;
    for(uint32_t index=0;index<d->num_params;++index) {
        const OsdiParamOpvar *entry=&d->param_opvar[index];
        uint32_t type=entry->flags&PARA_TY_MASK;
        if(type>PARA_TY_STR || (entry->flags>>30)!=(uint32_t)(index<d->num_instance_params))
            fail("invalid parameter descriptor");
        size_t count=entry->len?entry->len:1;
        size_t stride=type==PARA_TY_REAL?sizeof(double):(type==PARA_TY_INT?sizeof(int32_t):sizeof(char *));
        for(uint32_t scope=0;scope<=(index<d->num_instance_params);++scope) {
            if(count>remaining/stride)fail("parameter snapshot exceeds budget");
            remaining-=count*stride;
            void *p=d->access(instance,model,index,ACCESS_FLAG_READ|(scope?ACCESS_FLAG_INSTANCE:0));
            if(!p)fail("parameter read rejected");
            Observation *item=&rows[index*2+scope];
            item->data=allocate(count,stride);
            memcpy(item->data,p,count*stride);
            if(type==PARA_TY_STR) {
                char **values=item->data;
                for(size_t i=0;i<count;++i) {
                    if(!values[i])fail("missing string parameter");
                    size_t length=strnlen(values[i],remaining);
                    if(length==remaining)fail("string parameter exceeds snapshot budget");
                    char *copy=allocate(length+1,1);
                    memcpy(copy,values[i],length+1);
                    values[i]=copy;
                    remaining-=length+1;
                }
            }
            item->given=scope?d->given_flag_instance(instance,index):d->given_flag_model(model,index);
        }
    }
    return rows;
}

/* No addresses from the model survive in this snapshot. */
static void print_and_release(Observation *item,uint32_t type,uint32_t length) {
    if(!length)value(item->data,type);
    else {
        const char *name=type==PARA_TY_REAL?"real":(type==PARA_TY_INT?"integer":"string");
        printf("{\"kind\":\"%sArray\",\"%ss\":[",name,name);
        for(uint32_t i=0;i<length;++i) {
            if(i)putchar(',');
            if(type==PARA_TY_REAL)real(((double *)item->data)[i]);
            else if(type==PARA_TY_INT)printf("%d",((int32_t *)item->data)[i]);
            else string(((char **)item->data)[i]);
        }
        printf("]}");
    }
    if(type==PARA_TY_STR)
        for(uint32_t i=0;i<(length?length:1);++i)free(((char **)item->data)[i]);
    free(item->data);
}
static void print_parameters(OsdiDescriptor *d,void *instance,void *model,const bool *probed,
                             Observation *snapshot,const SetupLog *log,uint32_t setup_flags) {
    if(snapshot)setup_observations(log,setup_flags);
    printf(",\"parameters\":[");bool first=true;
    for(uint32_t index=0;index<d->num_params+(snapshot?d->num_opvars:0);++index)if(snapshot||probed[index]) {
        OsdiParamOpvar *entry=&d->param_opvar[index];uint32_t kind=entry->flags>>30,type=entry->flags&PARA_TY_MASK;
        if(!first)putchar(',');first=false;
        printf("{\"index\":%u,\"kind\":%u,\"type\":%u,\"names\":[",index,kind,type);
        for(uint32_t alias=0;alias<=entry->num_alias;++alias) { if(alias)putchar(',');string(entry->name[alias]); }
        putchar(']');
        if(snapshot) {
            printf(",\"arrayLength\":%u,\"units\":",entry->len);string(entry->units);
            printf(",\"description\":");string(entry->description);
            if(index>=d->num_params) {
                if(kind!=2 || type>PARA_TY_STR)fail("invalid operating point metadata");
                putchar('}');
                continue;
            }
        }
        for(uint32_t scope=0;scope<=(kind==1);++scope) {
            const char *name=scope?"instance":"model";
            printf(",\"%sValue\":",name);
            bool is_given;
            if(snapshot) {
                Observation *item=&snapshot[index*2+scope];
                print_and_release(item,type,entry->len);
                is_given=item->given;
            } else {
                value(d->access(instance,model,index,ACCESS_FLAG_READ|(scope?ACCESS_FLAG_INSTANCE:0)),type);
                is_given=scope?d->given_flag_instance(instance,index):d->given_flag_model(model,index);
            }
            printf(",\"%sGiven\":%s",name,is_given?"true":"false");
        }
        putchar('}');
    }
    putchar(']');
}

int main(int argc,char **argv) {
    if(argc<5)fail("usage: oracle library descriptorIndex kelvin ports [p:m|i:r|i|s:name=value] [v:node=value] [r:name]");
    double selected=number(argv[2]),temperature=number(argv[3]),ports=number(argv[4]);
    if(selected<0 || selected>UINT32_MAX || selected!=floor(selected) || temperature<=0 || ports<0 || ports>64 || ports!=floor(ports))fail("invalid preparation inputs");
    void *library=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);
    if(!library)fail(dlerror());
    uint32_t *major=dlsym(library,"OSDI_VERSION_MAJOR"),*minor=dlsym(library,"OSDI_VERSION_MINOR");
    uint32_t *count=dlsym(library,"OSDI_NUM_DESCRIPTORS"),*stride=dlsym(library,"OSDI_DESCRIPTOR_SIZE");
    unsigned char *descriptors=dlsym(library,"OSDI_DESCRIPTORS");
    if(!major||!minor||!count||!stride||!descriptors||*major!=0||*minor!=4||*stride<sizeof(OsdiDescriptor)||selected>=*count)fail("unsupported oracle ABI");
    OsdiDescriptor *d=(OsdiDescriptor *)(descriptors+(uint32_t)selected*(size_t)*stride);
    if(d->num_nodes==0||d->num_nodes>64||d->num_states>64||ports>d->num_terminals||d->num_params>8192||d->num_opvars>8192||d->num_instance_params>d->num_params)fail("oracle bounds exceeded");
    void (**logger)(void *,const char *,uint32_t)=dlsym(library,"osdi_log");
    if(logger)*logger=log_message;
    uint32_t n=d->num_nodes;
    void *model=allocate(d->model_size,1),*instance=allocate(d->instance_size,1);
    double *bias=allocate(n,sizeof(double));bool *bias_given=allocate(n,sizeof(bool));
    bool *given=allocate((size_t)d->num_params*2,sizeof(bool));
    bool *probed=allocate(d->num_params,sizeof(bool));
    char **owned=allocate((size_t)argc,sizeof(char *));uint32_t owned_count=0;
    /* With e:complete, eval outcomes are observations and the optional capabilities are reported. */
    bool complete=false,all_parameters=false,setup_only=false,operating_point=false;uint32_t limiting=0;bool nodeset=false;double *accepted=allocate(d->num_states,sizeof(double));
    uint32_t mode=0;double abstime=0,frequency=0;
    for(int argument=5;argument<argc;++argument) {
        char *assignment=strdup(argv[argument]);if(!assignment)fail("allocation failed");
        owned[owned_count++]=assignment;
        if(!strncmp(assignment,"r:",2)) { probed[parameter(d,assignment+2)]=true;continue; }
        char *equal=strchr(assignment,'=');if(!equal)fail("missing assignment value");*equal=0;
        if(!strcmp(assignment,"e:operating_point")) {
            if(strcmp(equal+1,"0")&&strcmp(equal+1,"1"))fail("invalid operating point request");
            operating_point=equal[1]=='1';continue;
        }
        if(!strcmp(assignment,"e:setup_only")) { setup_only=number(equal+1)!=0;continue; }
        if(!strcmp(assignment,"e:mode")) { double v=number(equal+1);if(v<0||v>4||v!=floor(v))fail("invalid mode");mode=(uint32_t)v;continue; }
        if(!strcmp(assignment,"e:complete")) { complete=number(equal+1)!=0;continue; }
        if(!strcmp(assignment,"e:all_parameters")||!strcmp(assignment,"e:all_numeric")) { all_parameters=number(equal+1)!=0;continue; }
        if(!strcmp(assignment,"e:limiting")) { limiting=(uint32_t)number(equal+1);if(limiting>2)fail("invalid limiting");continue; }
        if(!strcmp(assignment,"e:nodeset")) { nodeset=number(equal+1)!=0;continue; }
        if(!strncmp(assignment,"s:",2)) {
            double index=number(assignment+2);if(index<0||index>=d->num_states||index!=floor(index))fail("invalid state");
            accepted[(uint32_t)index]=number(equal+1);continue;
        }
        if(!strcmp(assignment,"e:time")) { abstime=number(equal+1);continue; }
        if(!strcmp(assignment,"e:frequency")) { frequency=number(equal+1);continue; }
        if(!strncmp(assignment,"v:",2)) {
            bool found=false;
            for(uint32_t index=0;index<n;++index)if(!strcmp(d->nodes[index].name,assignment+2)) {
                if(bias_given[index])fail("duplicate potential");
                bias[index]=number(equal+1);bias_given[index]=true;found=true;break;
            }
            if(!found)fail("unknown potential node");
            continue;
        }
        if(strlen(assignment)<7||assignment[0]!='p'||assignment[1]!=':'||assignment[3]!=':'||assignment[5]!=':')fail("invalid parameter assignment");
        uint32_t scope=assignment[2]=='m'?0:(assignment[2]=='i'?1:UINT32_MAX);
        uint32_t type=assignment[4]=='r'?PARA_TY_REAL:(assignment[4]=='i'?PARA_TY_INT:(assignment[4]=='s'?PARA_TY_STR:UINT32_MAX));
        uint32_t index=parameter(d,assignment+6);OsdiParamOpvar *entry=&d->param_opvar[index];
        uint32_t kind=entry->flags>>30;
        if(scope>1||type!=(entry->flags&PARA_TY_MASK)||entry->len||(scope==1&&kind!=1))fail("parameter type or scope mismatch");
        if(given[index*2+scope])fail("duplicate canonical or alias assignment");
        given[index*2+scope]=true;probed[index]=true;
        void *destination=d->access(instance,model,index,ACCESS_FLAG_SET|(scope?ACCESS_FLAG_INSTANCE:0));
        if(!destination)fail("parameter write rejected");
        if(type==PARA_TY_REAL)*(double *)destination=number(equal+1);
        else if(type==PARA_TY_INT) {
            double integer=number(equal+1);
            if(integer<INT32_MIN||integer>INT32_MAX||integer!=floor(integer))fail("invalid int32");
            *(int32_t *)destination=(int32_t)integer;
        } else *(char **)destination=equal+1;
    }
    if(setup_only&&!all_parameters)fail("setup observation requires a full snapshot");
    if(d->absdelay_count&&!complete&&!setup_only)fail("oracle bounds exceeded");
    uint32_t *limit_count=dlsym(library,"OSDI_LIM_TABLE_LEN");OsdiLimFunction *limits=dlsym(library,"OSDI_LIM_TABLE");
    for(uint32_t index=0;limiting&&limits&&index<*limit_count;++index) {
        if(strcmp(limits[index].name,"pnjlim")||limits[index].num_args!=2)fail("oracle has no such limit function");
        limits[index].func_ptr=(void *)limit_junction;
    }
    char *names[]={"gmin",NULL},*strings[]={NULL};double numeric[]={0};
    OsdiSimParas paras={names,numeric,strings,strings};OsdiInitInfo init={0};
    SetupLog log={0};
    d->setup_model(&log,model,&paras,&init);initialized(&init,"setup_model",all_parameters);
    uint32_t setup_flags=init.flags;
    init=(OsdiInitInfo){0};
    d->setup_instance(&log,instance,model,temperature,(uint32_t)ports,&paras,&init);
    initialized(&init,"setup_instance",all_parameters);
    setup_flags|=init.flags;
    Observation *snapshot=all_parameters?observe_parameters(d,instance,model):NULL;
    if(setup_only) {
        printf("{\"descriptor\":");string(d->name);
        print_parameters(d,instance,model,probed,snapshot,&log,setup_flags);
        puts("}");
        free(model);free(instance);free(bias);free(bias_given);free(given);free(probed);free(snapshot);free(accepted);
        for(uint32_t i=0;i<owned_count;++i)free(owned[i]);
        free(owned);
        if(dlclose(library))fail("oracle unload failed");
        return 0;
    }
    uint32_t *parent=allocate(n+1,sizeof(uint32_t));for(uint32_t index=0;index<=n;++index)parent[index]=index;
    bool *collapsed=checked(instance,d->instance_size,d->collapsed_offset,d->num_collapsible*sizeof(bool));
    for(uint32_t index=0;index<d->num_collapsible;++index)if(collapsed[index]) {
        uint32_t a=d->collapsible[index].node_1,b=d->collapsible[index].node_2;
        if(a>=n||(b!=UINT32_MAX&&b>=n))fail("invalid collapse node");
        a=representative(parent,a);b=representative(parent,b==UINT32_MAX?n:b);
        if(a==n)parent[b]=a;else if(b==n)parent[a]=b;else if(a<b)parent[b]=a;else parent[a]=b;
    }
    uint32_t *mapping=checked(instance,d->instance_size,d->node_mapping_offset,n*sizeof(uint32_t));
    uint32_t *dense=allocate(n,sizeof(uint32_t)),*root_to_dense=allocate(n+1,sizeof(uint32_t));
    for(uint32_t index=0;index<=n;++index)root_to_dense[index]=UINT32_MAX;
    uint32_t active=0;
    for(uint32_t index=0;index<n;++index) {
        uint32_t root=representative(parent,index);mapping[index]=root==n?0:root+1;
        if(root==n)dense[index]=UINT32_MAX;
        else { if(root_to_dense[root]==UINT32_MAX)root_to_dense[root]=active++;dense[index]=root_to_dense[root]; }
    }
    double *solve=allocate(n+1,sizeof(double)),*active_values=allocate(active,sizeof(double));
    bool *solve_given=allocate(n+1,sizeof(bool));
    for(uint32_t index=0;index<n;++index)if(bias_given[index]) {
        uint32_t root=mapping[index];
        if((!root&&bias[index]!=0)||(solve_given[root]&&solve[root]!=bias[index]))fail("conflicting aliased potentials");
        solve[root]=bias[index];solve_given[root]=true;
    }
    for(uint32_t index=0;index<n;++index) {
        bias[index]=solve[mapping[index]];
        if(dense[index]!=UINT32_MAX)active_values[dense[index]]=bias[index];
    }
    double *f=allocate(n,sizeof(double)),*q=allocate(n,sizeof(double));
    double *assembled_f=allocate(n+1,sizeof(double)),*assembled_q=allocate(n+1,sizeof(double));
    double *g=allocate((size_t)n*n,sizeof(double)),*c=allocate((size_t)n*n,sizeof(double));
    double **gptr=checked(instance,d->instance_size,d->jacobian_ptr_resist_offset,d->num_jacobian_entries*sizeof(double *));
    for(uint32_t index=0;index<d->num_jacobian_entries;++index) {
        OsdiJacobianEntry *entry=&d->jacobian_entries[index];
        if(entry->nodes.node_1>=n||entry->nodes.node_2>=n)fail("invalid Jacobian node");
        size_t position=(size_t)entry->nodes.node_1*n+entry->nodes.node_2;
        gptr[index]=&g[position];
        if(entry->react_ptr_off!=UINT32_MAX)*(double **)checked(instance,d->instance_size,entry->react_ptr_off,sizeof(double *))=&c[position];
    }
    double *previous_state=accepted,*next_state=allocate(d->num_states,sizeof(double));
    uint32_t flags=CALC_RESIST_RESIDUAL|CALC_REACT_RESIDUAL|CALC_RESIST_JACOBIAN|CALC_REACT_JACOBIAN;
    if(operating_point)flags|=CALC_OP;
    if(mode==0)flags|=ANALYSIS_DC|ANALYSIS_STATIC;
    else if(mode==1)flags|=ANALYSIS_AC;
    else if(mode==2)flags|=ANALYSIS_TRAN;
    else if(mode==3)flags|=ANALYSIS_TRAN|ANALYSIS_IC|ANALYSIS_STATIC;
    else flags|=ANALYSIS_AC|ANALYSIS_NOISE|CALC_NOISE;
    if(nodeset)flags|=ANALYSIS_NODESET;
    if(limiting)flags|=ENABLE_LIM|CALC_RESIST_LIM_RHS|CALC_REACT_LIM_RHS;
    if(limiting==1)flags|=INIT_LIM;
    if(abstime<0 || (mode!=2 && abstime!=0) || (mode==4 ? frequency<=0 : frequency!=0))fail("invalid dynamic context");
    OsdiSimInfo info={.paras=paras,.abstime=abstime,.prev_solve=solve,.prev_state=previous_state,.next_state=next_state,.flags=flags};
    uint32_t returned=d->eval(NULL,instance,model,&info);
    if(returned && (!complete||(returned&~(uint32_t)(EVAL_RET_FLAG_LIM|EVAL_RET_FLAG_FINISH|EVAL_RET_FLAG_STOP)))) { printf("{\"failure\":{\"stage\":\"eval\",\"flags\":%u}}\n",returned);return 2; }
    d->load_residual_resist(instance,model,assembled_f);d->load_residual_react(instance,model,assembled_q);
    d->load_jacobian_resist(instance,model);d->load_jacobian_react(instance,model,1);
    for(uint32_t index=0;index<n;++index) {
        if(d->nodes[index].resist_residual_off!=UINT32_MAX)f[index]=*(double *)checked(instance,d->instance_size,d->nodes[index].resist_residual_off,sizeof(double));
        if(d->nodes[index].react_residual_off!=UINT32_MAX)q[index]=*(double *)checked(instance,d->instance_size,d->nodes[index].react_residual_off,sizeof(double));
    }
    printf("{\"schema\":\"osdi.independent-point.v1\",\"descriptor\":");string(d->name);
    printf(",\"descriptorIndex\":%u,\"evaluationFlags\":%u,\"modelFlags\":%u,\"stateCount\":%u,\"nodes\":[",(uint32_t)selected,flags,returned,d->num_states);
    for(uint32_t index=0;index<n;++index) { if(index)putchar(',');string(d->nodes[index].name); }
    printf("],\"nodeMetadata\":[");
    for(uint32_t index=0;index<n;++index) {
        if(index)putchar(',');printf("{\"units\":");string(d->nodes[index].units);
        printf(",\"residualUnits\":");string(d->nodes[index].residual_units);
        printf(",\"isFlow\":%s}",d->nodes[index].is_flow?"true":"false");
    }
    printf("],\"collapseMap\":[");
    for(uint32_t index=0;index<n;++index) { if(index)putchar(',');if(dense[index]==UINT32_MAX)printf("null");else printf("%u",dense[index]); }
    printf("],\"localUnknowns\":");vector(active_values,active);
    printf(",\"rawPotentials\":");vector(bias,n);
    printf(",\"f\":");vector(f,n);printf(",\"q\":");vector(q,n);
    printf(",\"g\":");vector(g,n*n);printf(",\"c\":");vector(c,n*n);
    printf(",\"nextState\":");vector(next_state,d->num_states);
    double *noise=allocate(d->num_noise_src,sizeof(double));
    if(mode==4 && d->num_noise_src)d->load_noise(instance,model,frequency,noise);
    printf(",\"noiseDensities\":");noise_vector(noise,mode==4?d->num_noise_src:0);
    printf(",\"noiseSources\":[");
    for(uint32_t index=0;index<d->num_noise_src;++index) {
        if(index)putchar(',');printf("{\"name\":");string(d->noise_sources[index].name);
        printf(",\"kind\":");if(d->noise_source_type)printf("%u",d->noise_source_type[index]);else printf("null");
        printf(",\"positiveNodeIndex\":%u,\"negativeNodeIndex\":",d->noise_sources[index].nodes.node_1);
        if(d->noise_sources[index].nodes.node_2==UINT32_MAX)printf("null");else printf("%u",d->noise_sources[index].nodes.node_2);
        putchar('}');
    }
    putchar(']');
    printf(",\"maximumTimestep\":");
    double bound=d->bound_step_offset==UINT32_MAX?INFINITY:*(double *)checked(instance,d->instance_size,d->bound_step_offset,sizeof(double));
    if(isinf(bound)&&bound>0)printf("null");else real(bound);
    print_parameters(d,instance,model,probed,snapshot,&log,setup_flags);
    if(complete) {
        printf(",\"operatingPoint\":[");
        for(uint32_t index=d->num_params;operating_point&&index<d->num_params+d->num_opvars;++index) {
            OsdiParamOpvar *entry=&d->param_opvar[index];if(entry->len)fail("array observation is unsupported");
            if(index!=d->num_params)putchar(',');
            printf("{\"name\":");string(entry->name[0]);printf(",\"value\":");
            observation(d->access(instance,model,index,ACCESS_FLAG_READ|ACCESS_FLAG_INSTANCE),entry->flags&PARA_TY_MASK);putchar('}');
        }
        putchar(']');
        if(limiting) { corrections("limitF",d,instance,true);corrections("limitQ",d,instance,false); }
        else printf(",\"limitF\":[],\"limitQ\":[]");
        printf(",\"noiseParameters\":[");
        double *power=allocate(d->num_noise_src,sizeof(double)),*exponent=allocate(d->num_noise_src,sizeof(double));bool separate=false;
        if(mode==4 && d->num_noise_src)d->load_noise_params(instance,model,power,exponent);
        for(uint32_t index=0;mode==4 && index<d->num_noise_src;++index) {
            if(d->noise_source_type[index]==NOISE_TYPE_TABLE)continue;
            if(separate)putchar(',');separate=true;
            printf("{\"index\":%u,\"power\":",index);real(fabs(power[index]));printf(",\"exponent\":");real(exponent[index]);putchar('}');
        }
        free(power);free(exponent);printf("],\"delays\":[");
        for(uint32_t index=0;index<d->absdelay_count;++index) {
            const OsdiAbsDelayInfo *delay=d->absdelay_info+index;if(index)putchar(',');
            printf("{\"positive\":%u,\"negative\":%u,\"output\":%u,\"delaySeconds\":",delay->input_node_1,delay->input_node_2,delay->output_node);
            real(*(double *)checked(instance,d->instance_size,delay->delay_offset,sizeof(double)));
            if(delay->max_delay_offset!=UINT32_MAX) {
                printf(",\"maximumDelaySeconds\":");real(*(double *)checked(instance,d->instance_size,delay->max_delay_offset,sizeof(double)));
            }
            putchar('}');
        }
        printf("],\"inputs\":[");
        for(uint32_t index=0;index<d->num_inputs;++index)
            printf("%s[%u,%u]",index?",":"",d->inputs[index].node_1,d->inputs[index].node_2);
        putchar(']');descriptions(library);
    }
    puts("}");
    free(model);free(instance);free(bias);free(bias_given);free(given);free(probed);free(snapshot);
    free(parent);free(dense);free(root_to_dense);free(solve);free(active_values);free(solve_given);
    free(noise);free(f);free(q);free(assembled_f);free(assembled_q);free(g);free(c);free(previous_state);free(next_state);
    for(uint32_t index=0;index<owned_count;++index)free(owned[index]);free(owned);
    if(dlclose(library))fail("oracle unload failed");return 0;
}
